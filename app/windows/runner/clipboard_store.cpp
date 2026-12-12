#include "clipboard_store.h"

#include <shlwapi.h>
#include <wincodec.h>

#include <cstring>

#include "utils.h"
#include "win_com.h"

namespace keelune::win {

namespace {

constexpr uint64_t kMaxRawClipboardBytes = 64ULL * 1024ULL * 1024ULL;
constexpr uint8_t kPngSignature[8] = {137, 80, 78, 71, 13, 10, 26, 10};

struct ClipboardGuard {
  bool opened = false;
  DWORD last_error = 0;

  explicit ClipboardGuard(HWND owner) {
    for (int attempt = 0; attempt < 5; ++attempt) {
      if (::OpenClipboard(owner)) {
        opened = true;
        return;
      }
      last_error = ::GetLastError();
      if (last_error != ERROR_ACCESS_DENIED) {
        return;
      }
      ::Sleep(10);
    }
  }

  ~ClipboardGuard() {
    if (opened) {
      ::CloseClipboard();
    }
  }
};

struct GlobalLockGuard {
  HGLOBAL handle = nullptr;
  const void* data = nullptr;

  explicit GlobalLockGuard(HGLOBAL h) : handle(h) {
    if (handle != nullptr) {
      data = ::GlobalLock(handle);
    }
  }

  ~GlobalLockGuard() {
    if (data != nullptr) {
      ::GlobalUnlock(handle);
    }
  }
};

bool SetDwordClipboardFormat(UINT format, DWORD value) {
  HGLOBAL mem = ::GlobalAlloc(GMEM_MOVEABLE, sizeof(DWORD));
  if (mem == nullptr) {
    return false;
  }
  void* dst = ::GlobalLock(mem);
  if (dst == nullptr) {
    ::GlobalFree(mem);
    return false;
  }
  std::memcpy(dst, &value, sizeof(DWORD));
  ::GlobalUnlock(mem);
  if (::SetClipboardData(format, mem) == nullptr) {
    ::GlobalFree(mem);
    return false;
  }
  return true;
}

std::optional<uint32_t> ParseSequenceToken(std::string_view token) {
  if (token.empty() || token.size() > 10) {
    return std::nullopt;
  }
  uint64_t acc = 0;
  for (const char ch : token) {
    if (ch < '0' || ch > '9') {
      return std::nullopt;
    }
    acc = acc * 10 + static_cast<uint64_t>(ch - '0');
    if (acc > UINT32_MAX) {
      return std::nullopt;
    }
  }
  return static_cast<uint32_t>(acc);
}

std::optional<std::vector<uint8_t>> ReadClipboardFormatBytes(UINT format, bool* too_large) {
  *too_large = false;
  if (!::IsClipboardFormatAvailable(format)) {
    return std::nullopt;
  }
  HANDLE data_handle = ::GetClipboardData(format);
  if (data_handle == nullptr) {
    return std::nullopt;
  }
  const SIZE_T size = ::GlobalSize(data_handle);
  if (size == 0) {
    return std::nullopt;
  }
  if (size > kMaxRawClipboardBytes) {
    *too_large = true;
    return std::nullopt;
  }
  GlobalLockGuard lock(static_cast<HGLOBAL>(data_handle));
  if (lock.data == nullptr) {
    return std::nullopt;
  }
  const auto* raw = static_cast<const uint8_t*>(lock.data);
  return std::vector<uint8_t>(raw, raw + size);
}

bool BuildBmpFromDib(const std::vector<uint8_t>& dib, std::vector<uint8_t>* out_bmp) {
  if (dib.size() < sizeof(BITMAPINFOHEADER)) {
    return false;
  }
  BITMAPINFOHEADER bih{};
  std::memcpy(&bih, dib.data(), sizeof(bih));
  if (bih.biSize < sizeof(BITMAPINFOHEADER) || bih.biSize > dib.size()) {
    return false;
  }
  uint64_t extra_bytes = 0;
  if (bih.biSize == sizeof(BITMAPINFOHEADER) && bih.biCompression == BI_BITFIELDS) {
    extra_bytes += 3 * sizeof(DWORD);
  }
  if (bih.biBitCount <= 8) {
    const uint64_t palette_count =
        bih.biClrUsed != 0 ? static_cast<uint64_t>(bih.biClrUsed) : (1ULL << bih.biBitCount);
    if (palette_count > 256) {
      return false;
    }
    extra_bytes += palette_count * sizeof(RGBQUAD);
  }
  const uint64_t header_end = static_cast<uint64_t>(bih.biSize) + extra_bytes;
  if (header_end > dib.size()) {
    return false;
  }
  const uint64_t total_size = sizeof(BITMAPFILEHEADER) + dib.size();
  if (total_size > UINT32_MAX || sizeof(BITMAPFILEHEADER) + header_end > UINT32_MAX) {
    return false;
  }
  BITMAPFILEHEADER bfh{};
  bfh.bfType = 0x4D42;
  bfh.bfSize = static_cast<DWORD>(total_size);
  bfh.bfOffBits = static_cast<DWORD>(sizeof(BITMAPFILEHEADER) + header_end);
  out_bmp->resize(static_cast<size_t>(total_size));
  std::memcpy(out_bmp->data(), &bfh, sizeof(bfh));
  std::memcpy(out_bmp->data() + sizeof(bfh), dib.data(), dib.size());
  return true;
}

bool HasPngSignature(const std::vector<uint8_t>& bytes) {
  return bytes.size() >= sizeof(kPngSignature) &&
         std::memcmp(bytes.data(), kPngSignature, sizeof(kPngSignature)) == 0;
}

FileResult<std::vector<uint8_t>> DecodeWithWic(
    const std::vector<uint8_t>& input, REFGUID container_guid, int64_t max_edge_px,
    int64_t max_bytes, bool reencode_to_png) {
  if (input.size() > UINT32_MAX) {
    return FileResult<std::vector<uint8_t>>::Err("tooLarge");
  }
  ComScope com;
  if (!com.ok()) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(com.hr));
  }
  ComPtr<IWICImagingFactory> factory;
  HRESULT hr = ::CoCreateInstance(
      CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory.ptr));
  if (FAILED(hr) || factory.ptr == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  ComPtr<IStream> in_stream;
  in_stream.ptr = ::SHCreateMemStream(input.data(), static_cast<UINT>(input.size()));
  if (in_stream.ptr == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  ComPtr<IWICBitmapDecoder> decoder;
  hr = factory.ptr->CreateDecoder(
      container_guid, nullptr, &decoder.ptr);
  if (FAILED(hr) || decoder.ptr == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  hr = decoder.ptr->Initialize(in_stream.ptr, WICDecodeMetadataCacheOnDemand);
  if (FAILED(hr)) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  ComPtr<IWICBitmapFrameDecode> frame;
  hr = decoder.ptr->GetFrame(0, &frame.ptr);
  if (FAILED(hr) || frame.ptr == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  UINT width = 0;
  UINT height = 0;
  hr = frame.ptr->GetSize(&width, &height);
  if (FAILED(hr) || width == 0 || height == 0) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  if (static_cast<int64_t>(width) > max_edge_px || static_cast<int64_t>(height) > max_edge_px) {
    return FileResult<std::vector<uint8_t>>::Err("tooLarge");
  }
  if (!reencode_to_png) {
    return FileResult<std::vector<uint8_t>>::Ok(input);
  }

  ComPtr<IStream> out_stream;
  hr = ::CreateStreamOnHGlobal(nullptr, TRUE, &out_stream.ptr);
  if (FAILED(hr) || out_stream.ptr == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  ComPtr<IWICBitmapEncoder> encoder;
  hr = factory.ptr->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder.ptr);
  if (FAILED(hr) || encoder.ptr == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  hr = encoder.ptr->Initialize(out_stream.ptr, WICBitmapEncoderNoCache);
  if (FAILED(hr)) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  ComPtr<IWICBitmapFrameEncode> out_frame;
  hr = encoder.ptr->CreateNewFrame(&out_frame.ptr, nullptr);
  if (FAILED(hr) || out_frame.ptr == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  hr = out_frame.ptr->Initialize(nullptr);
  if (FAILED(hr)) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  hr = out_frame.ptr->WriteSource(frame.ptr, nullptr);
  if (FAILED(hr)) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  hr = out_frame.ptr->Commit();
  if (FAILED(hr)) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  hr = encoder.ptr->Commit();
  if (FAILED(hr)) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }

  HGLOBAL out_global = nullptr;
  hr = ::GetHGlobalFromStream(out_stream.ptr, &out_global);
  if (FAILED(hr) || out_global == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  STATSTG stat{};
  hr = out_stream.ptr->Stat(&stat, STATFLAG_NONAME);
  if (FAILED(hr)) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  if (stat.cbSize.QuadPart > static_cast<ULONGLONG>(max_bytes)) {
    return FileResult<std::vector<uint8_t>>::Err("tooLarge");
  }
  const size_t png_size = static_cast<size_t>(stat.cbSize.QuadPart);
  GlobalLockGuard lock(out_global);
  if (lock.data == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  const auto* bytes = static_cast<const uint8_t*>(lock.data);
  return FileResult<std::vector<uint8_t>>::Ok(std::vector<uint8_t>(bytes, bytes + png_size));
}

}  // namespace

FileResult<std::string> WriteClipboardText(
    HWND owner, std::string_view text_utf8, bool concealed) {
  auto wide = Utf16FromUtf8(text_utf8);
  if (!wide) {
    return FileResult<std::string>::Err("invalidArgument");
  }

  DWORD sequence = 0;
  {
    ClipboardGuard guard(owner);
    if (!guard.opened) {
      SecureWipe(*wide);
      return FileResult<std::string>::Err("io", Win32Error(guard.last_error));
    }
    if (!::EmptyClipboard()) {
      const DWORD err = ::GetLastError();
      SecureWipe(*wide);
      return FileResult<std::string>::Err("io", Win32Error(err));
    }

    const size_t byte_len = (wide->size() + 1) * sizeof(wchar_t);
    HGLOBAL mem = ::GlobalAlloc(GMEM_MOVEABLE, byte_len);
    if (mem == nullptr) {
      const DWORD err = ::GetLastError();
      SecureWipe(*wide);
      return FileResult<std::string>::Err("io", Win32Error(err));
    }
    void* dst = ::GlobalLock(mem);
    if (dst == nullptr) {
      const DWORD err = ::GetLastError();
      ::GlobalFree(mem);
      SecureWipe(*wide);
      return FileResult<std::string>::Err("io", Win32Error(err));
    }
    std::memcpy(dst, wide->c_str(), byte_len);
    ::GlobalUnlock(mem);
    SecureWipe(*wide);

    if (::SetClipboardData(CF_UNICODETEXT, mem) == nullptr) {
      const DWORD err = ::GetLastError();
      ::GlobalFree(mem);
      return FileResult<std::string>::Err("io", Win32Error(err));
    }

    if (concealed) {
      static const UINT kExcludeMonitor =
          ::RegisterClipboardFormatW(L"ExcludeClipboardContentFromMonitorProcessing");
      static const UINT kHistory = ::RegisterClipboardFormatW(L"CanIncludeInClipboardHistory");
      static const UINT kCloud = ::RegisterClipboardFormatW(L"CanUploadToCloudClipboard");
      if ((kExcludeMonitor != 0 && !SetDwordClipboardFormat(kExcludeMonitor, 0)) ||
          (kHistory != 0 && !SetDwordClipboardFormat(kHistory, 0)) ||
          (kCloud != 0 && !SetDwordClipboardFormat(kCloud, 0))) {
        const DWORD err = ::GetLastError();
        ::EmptyClipboard();
        return FileResult<std::string>::Err("io", Win32Error(err));
      }
    }
    sequence = ::GetClipboardSequenceNumber();
  }
  if (::GetClipboardOwner() == owner) {
    sequence = ::GetClipboardSequenceNumber();
  }
  return FileResult<std::string>::Ok(std::to_string(sequence));
}

ClipboardClearResult ClearClipboardIfToken(HWND owner, std::string_view token) {
  auto expected = ParseSequenceToken(token);
  if (!expected) {
    return ClipboardClearResult{ClipboardClearStatus::kFailed};
  }
  if (::GetClipboardSequenceNumber() != *expected) {
    return ClipboardClearResult{ClipboardClearStatus::kOwnerChanged};
  }
  ClipboardGuard guard(owner);
  if (!guard.opened) {
    return ClipboardClearResult{ClipboardClearStatus::kFailed};
  }
  if (::GetClipboardSequenceNumber() != *expected) {
    return ClipboardClearResult{ClipboardClearStatus::kOwnerChanged};
  }
  if (!::EmptyClipboard()) {
    return ClipboardClearResult{ClipboardClearStatus::kFailed};
  }
  return ClipboardClearResult{ClipboardClearStatus::kCleared};
}

FileResult<std::vector<uint8_t>> ProcessClipboardImageBytes(
    const std::optional<std::vector<uint8_t>>& png_bytes,
    const std::optional<std::vector<uint8_t>>& dib_bytes,
    int64_t max_edge_px, int64_t max_bytes) {
  if (max_edge_px <= 0 || max_bytes <= 0) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  if (png_bytes.has_value()) {
    if (static_cast<int64_t>(png_bytes->size()) > max_bytes) {
      return FileResult<std::vector<uint8_t>>::Err("tooLarge");
    }
    if (!HasPngSignature(*png_bytes)) {
      return FileResult<std::vector<uint8_t>>::Err("failed");
    }
    return DecodeWithWic(*png_bytes, GUID_ContainerFormatPng, max_edge_px, max_bytes, false);
  }
  if (!dib_bytes.has_value()) {
    return FileResult<std::vector<uint8_t>>::Err("empty");
  }
  std::vector<uint8_t> bmp;
  if (!BuildBmpFromDib(*dib_bytes, &bmp)) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  auto result = DecodeWithWic(bmp, GUID_ContainerFormatBmp, max_edge_px, max_bytes, true);
  SecureWipe(bmp);
  return result;
}

FileResult<std::vector<uint8_t>> ReadClipboardImage(
    HWND owner, int64_t max_edge_px, int64_t max_bytes) {
  if (max_edge_px <= 0 || max_bytes <= 0) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  static const UINT kPngFormat = ::RegisterClipboardFormatW(L"PNG");
  std::optional<std::vector<uint8_t>> png_bytes;
  std::optional<std::vector<uint8_t>> dib_bytes;
  {
    ClipboardGuard guard(owner);
    if (!guard.opened) {
      return FileResult<std::vector<uint8_t>>::Err("failed", Win32Error(guard.last_error));
    }
    bool too_large = false;
    if (kPngFormat != 0) {
      png_bytes = ReadClipboardFormatBytes(kPngFormat, &too_large);
      if (too_large) {
        return FileResult<std::vector<uint8_t>>::Err("tooLarge");
      }
    }
    if (!png_bytes.has_value()) {
      dib_bytes = ReadClipboardFormatBytes(CF_DIBV5, &too_large);
      if (!dib_bytes.has_value() && !too_large) {
        dib_bytes = ReadClipboardFormatBytes(CF_DIB, &too_large);
      }
      if (too_large) {
        return FileResult<std::vector<uint8_t>>::Err("tooLarge");
      }
    }
  }
  auto result = ProcessClipboardImageBytes(png_bytes, dib_bytes, max_edge_px, max_bytes);
  if (png_bytes.has_value()) {
    SecureWipe(*png_bytes);
  }
  if (dib_bytes.has_value()) {
    SecureWipe(*dib_bytes);
  }
  return result;
}

}  // namespace keelune::win
