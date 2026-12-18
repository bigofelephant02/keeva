#include "screen_capture.h"

#include <shlwapi.h>
#include <wincodec.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <limits>
#include <unordered_set>

#include "utils.h"
#include "win_com.h"

namespace keeva::win {

namespace {

struct PixelBufferWiper {
  std::vector<uint8_t>* buf = nullptr;
  ~PixelBufferWiper() {
    if (buf != nullptr) {
      SecureWipe(*buf);
    }
  }
};

struct RawMemoryWiper {
  void* ptr = nullptr;
  size_t bytes = 0;
  ~RawMemoryWiper() {
    if (ptr != nullptr && bytes > 0) {
      ::SecureZeroMemory(ptr, bytes);
    }
  }
};

struct HGlobalStreamWiper {
  IStream* stream = nullptr;
  ~HGlobalStreamWiper() {
    if (stream == nullptr) {
      return;
    }
    HGLOBAL hg = nullptr;
    if (SUCCEEDED(::GetHGlobalFromStream(stream, &hg)) && hg != nullptr) {
      const SIZE_T sz = ::GlobalSize(hg);
      if (sz > 0) {
        void* p = ::GlobalLock(hg);
        if (p != nullptr) {
          ::SecureZeroMemory(p, sz);
          ::GlobalUnlock(hg);
        }
      }
    }
  }
};

struct ScreenDcGuard {
  HDC dc = nullptr;
  ~ScreenDcGuard() {
    if (dc != nullptr) {
      ::ReleaseDC(nullptr, dc);
    }
  }
};

struct MemoryDcGuard {
  HDC dc = nullptr;
  ~MemoryDcGuard() {
    if (dc != nullptr) {
      ::DeleteDC(dc);
    }
  }
};

struct GdiObjectGuard {
  HGDIOBJ obj = nullptr;
  ~GdiObjectGuard() {
    if (obj != nullptr) {
      ::DeleteObject(obj);
    }
  }
};

uint32_t ParseDisplayDeviceId(const wchar_t* device_name) {
  if (device_name == nullptr) {
    return 0;
  }
  const size_t len = std::wcslen(device_name);
  size_t end = len;
  while (end > 0 && (device_name[end - 1] < L'0' || device_name[end - 1] > L'9')) {
    --end;
  }
  if (end == 0) {
    return 0;
  }
  size_t start = end;
  while (start > 0 && device_name[start - 1] >= L'0' && device_name[start - 1] <= L'9') {
    --start;
  }
  uint64_t val = 0;
  for (size_t i = start; i < end; ++i) {
    val = val * 10 + static_cast<uint64_t>(device_name[i] - L'0');
    if (val > std::numeric_limits<uint32_t>::max()) {
      return 0;
    }
  }
  return static_cast<uint32_t>(val);
}

struct EnumMonitorState {
  std::vector<DisplayMonitorInfo> monitors;
  std::unordered_set<uint32_t> used_ids;
  uint32_t fallback_counter = 1;
};

BOOL CALLBACK EnumDisplayMonitorProc(
    HMONITOR hmonitor, HDC, LPRECT, LPARAM lparam) {
  auto* state = reinterpret_cast<EnumMonitorState*>(lparam);
  MONITORINFOEXW info{};
  info.cbSize = sizeof(info);
  if (!::GetMonitorInfoW(hmonitor, &info)) {
    return TRUE;
  }
  uint32_t id = ParseDisplayDeviceId(info.szDevice);
  if (id == 0 || state->used_ids.count(id) != 0) {
    while (state->used_ids.count(state->fallback_counter) != 0) {
      ++state->fallback_counter;
    }
    id = state->fallback_counter++;
  }
  state->used_ids.insert(id);

  DisplayMonitorInfo entry;
  entry.id = id;
  entry.handle = hmonitor;
  entry.rect = info.rcMonitor;
  entry.is_primary = (info.dwFlags & MONITORINFOF_PRIMARY) != 0;
  state->monitors.push_back(entry);
  return TRUE;
}

}  // namespace

std::optional<std::pair<int, int>> ComputeBoundedDimensions(
    int width, int height, int64_t max_edge_px) {
  if (width <= 0 || height <= 0 || max_edge_px <= 0) {
    return std::nullopt;
  }
  const int64_t capped_max =
      std::min<int64_t>(max_edge_px, std::numeric_limits<int>::max());
  if (width <= capped_max && height <= capped_max) {
    return std::make_pair(width, height);
  }
  if (width >= height) {
    const int64_t scaled_h = (static_cast<int64_t>(height) * capped_max) / static_cast<int64_t>(width);
    const int dst_h = static_cast<int>(std::clamp<int64_t>(scaled_h, 1, capped_max));
    return std::make_pair(static_cast<int>(capped_max), dst_h);
  }
  const int64_t scaled_w = (static_cast<int64_t>(width) * capped_max) / static_cast<int64_t>(height);
  const int dst_w = static_cast<int>(std::clamp<int64_t>(scaled_w, 1, capped_max));
  return std::make_pair(dst_w, static_cast<int>(capped_max));
}

std::optional<DisplayMonitorInfo> SelectCaptureDisplay(
    const std::vector<DisplayMonitorInfo>& monitors,
    std::optional<uint32_t> requested_id,
    HMONITOR preferred_monitor) {
  if (monitors.empty()) {
    return std::nullopt;
  }
  if (requested_id.has_value()) {
    for (const auto& mon : monitors) {
      if (mon.id == *requested_id) {
        return mon;
      }
    }
    return std::nullopt;
  }
  if (preferred_monitor != nullptr) {
    for (const auto& mon : monitors) {
      if (mon.handle == preferred_monitor) {
        return mon;
      }
    }
  }
  for (const auto& mon : monitors) {
    if (mon.is_primary) {
      return mon;
    }
  }
  return monitors.front();
}

bool EnsureWindowExcludedFromCapture(HWND hwnd) {
  DWORD affinity = WDA_NONE;
  if (!::GetWindowDisplayAffinity(hwnd, &affinity) || affinity != WDA_EXCLUDEFROMCAPTURE) {
    ::SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE);
    affinity = WDA_NONE;
    ::GetWindowDisplayAffinity(hwnd, &affinity);
  }
  return affinity == WDA_EXCLUDEFROMCAPTURE;
}

ScreenCaptureContext SnapshotScreenCaptureContext(
    HWND owner, bool exclude_self, const std::vector<HWND>& extra_windows) {
  ScreenCaptureContext ctx{};
  if (owner == nullptr) {
    ctx.self_exclusion_verified = !exclude_self;
    return ctx;
  }
  ctx.owner_monitor = ::MonitorFromWindow(owner, MONITOR_DEFAULTTONEAREST);
  if (exclude_self) {
    bool all_excluded = EnsureWindowExcludedFromCapture(owner);
    for (HWND extra : extra_windows) {
      if (extra == nullptr || extra == owner || !::IsWindow(extra) || !::IsWindowVisible(extra)) {
        continue;
      }
      if (!EnsureWindowExcludedFromCapture(extra)) {
        all_excluded = false;
      }
    }
    ctx.self_exclusion_verified = all_excluded;
  }
  return ctx;
}

FileResult<std::vector<uint8_t>> EncodeBoundedGrayscalePng(
    const uint8_t* bgra_pixels,
    int width,
    int height,
    int stride_bytes,
    int64_t max_edge_px,
    int64_t max_bytes) {
  if (bgra_pixels == nullptr || width <= 0 || height <= 0 || max_edge_px <= 0 || max_bytes <= 0) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  const int64_t min_stride = static_cast<int64_t>(width) * 4;
  if (static_cast<int64_t>(stride_bytes) < min_stride) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  const auto dims = ComputeBoundedDimensions(width, height, max_edge_px);
  if (!dims.has_value()) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  const int dst_w = dims->first;
  const int dst_h = dims->second;

  const uint64_t total_input_bytes =
      static_cast<uint64_t>(stride_bytes) * static_cast<uint64_t>(height);
  if (total_input_bytes > std::numeric_limits<UINT>::max()) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  std::vector<uint8_t> mutable_bgra(
      bgra_pixels, bgra_pixels + static_cast<size_t>(total_input_bytes));
  PixelBufferWiper input_wiper{&mutable_bgra};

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

  ComPtr<IWICBitmap> src_bitmap;
  hr = factory.ptr->CreateBitmapFromMemory(
      static_cast<UINT>(width),
      static_cast<UINT>(height),
      GUID_WICPixelFormat32bppBGRA,
      static_cast<UINT>(stride_bytes),
      static_cast<UINT>(total_input_bytes),
      mutable_bgra.data(),
      &src_bitmap.ptr);
  if (FAILED(hr) || src_bitmap.ptr == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }

  IWICBitmapSource* source_for_gray = src_bitmap.ptr;
  ComPtr<IWICBitmapScaler> scaler;
  if (dst_w != width || dst_h != height) {
    hr = factory.ptr->CreateBitmapScaler(&scaler.ptr);
    if (FAILED(hr) || scaler.ptr == nullptr) {
      return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
    }
    hr = scaler.ptr->Initialize(
        src_bitmap.ptr,
        static_cast<UINT>(dst_w),
        static_cast<UINT>(dst_h),
        WICBitmapInterpolationModeFant);
    if (FAILED(hr)) {
      return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
    }
    source_for_gray = scaler.ptr;
  }

  ComPtr<IWICFormatConverter> converter;
  hr = factory.ptr->CreateFormatConverter(&converter.ptr);
  if (FAILED(hr) || converter.ptr == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  hr = converter.ptr->Initialize(
      source_for_gray,
      GUID_WICPixelFormat8bppGray,
      WICBitmapDitherTypeNone,
      nullptr,
      0.0,
      WICBitmapPaletteTypeCustom);
  if (FAILED(hr)) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }

  ComPtr<IStream> out_stream;
  hr = ::CreateStreamOnHGlobal(nullptr, TRUE, &out_stream.ptr);
  if (FAILED(hr) || out_stream.ptr == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  HGlobalStreamWiper stream_wiper{out_stream.ptr};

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
  hr = out_frame.ptr->SetSize(static_cast<UINT>(dst_w), static_cast<UINT>(dst_h));
  if (FAILED(hr)) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  WICPixelFormatGUID target_format = GUID_WICPixelFormat8bppGray;
  hr = out_frame.ptr->SetPixelFormat(&target_format);
  if (FAILED(hr)) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  hr = out_frame.ptr->WriteSource(converter.ptr, nullptr);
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

  STATSTG stat{};
  hr = out_stream.ptr->Stat(&stat, STATFLAG_NONAME);
  if (FAILED(hr)) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  if (stat.cbSize.QuadPart > static_cast<ULONGLONG>(max_bytes)) {
    return FileResult<std::vector<uint8_t>>::Err("tooLarge");
  }
  HGLOBAL out_global = nullptr;
  hr = ::GetHGlobalFromStream(out_stream.ptr, &out_global);
  if (FAILED(hr) || out_global == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(hr));
  }
  const size_t png_size = static_cast<size_t>(stat.cbSize.QuadPart);
  void* locked = ::GlobalLock(out_global);
  if (locked == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  const auto* bytes = static_cast<const uint8_t*>(locked);
  std::vector<uint8_t> out(bytes, bytes + png_size);
  ::GlobalUnlock(out_global);
  return FileResult<std::vector<uint8_t>>::Ok(std::move(out));
}

FileResult<std::vector<uint8_t>> CaptureScreenImagePng(
    const ScreenCaptureContext& context,
    std::optional<uint32_t> display_id,
    bool exclude_self,
    int64_t max_edge_px,
    int64_t max_bytes) {
  if (max_edge_px <= 0 || max_bytes <= 0) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  if (exclude_self && !context.self_exclusion_verified) {
    return FileResult<std::vector<uint8_t>>::Err("unavailable");
  }

  EnumMonitorState enum_state;
  ::EnumDisplayMonitors(
      nullptr, nullptr, EnumDisplayMonitorProc, reinterpret_cast<LPARAM>(&enum_state));
  const auto selected = SelectCaptureDisplay(
      enum_state.monitors, display_id, context.owner_monitor);
  if (!selected.has_value()) {
    return FileResult<std::vector<uint8_t>>::Err("unavailable");
  }

  const int width = static_cast<int>(selected->rect.right - selected->rect.left);
  const int height = static_cast<int>(selected->rect.bottom - selected->rect.top);
  if (width <= 0 || height <= 0) {
    return FileResult<std::vector<uint8_t>>::Err("unavailable");
  }

  ScreenDcGuard screen_dc{::GetDC(nullptr)};
  if (screen_dc.dc == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("unavailable", Win32Error(::GetLastError()));
  }
  MemoryDcGuard mem_dc{::CreateCompatibleDC(screen_dc.dc)};
  if (mem_dc.dc == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed", Win32Error(::GetLastError()));
  }

  BITMAPINFO bmi{};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = width;
  bmi.bmiHeader.biHeight = -height;
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;

  void* dib_bits = nullptr;
  GdiObjectGuard dib{::CreateDIBSection(
      screen_dc.dc, &bmi, DIB_RGB_COLORS, &dib_bits, nullptr, 0)};
  if (dib.obj == nullptr || dib_bits == nullptr) {
    return FileResult<std::vector<uint8_t>>::Err("failed", Win32Error(::GetLastError()));
  }
  const size_t dib_byte_count =
      static_cast<size_t>(width) * static_cast<size_t>(height) * 4;
  RawMemoryWiper dib_wiper{dib_bits, dib_byte_count};

  HGDIOBJ old_obj = ::SelectObject(mem_dc.dc, dib.obj);
  if (old_obj == nullptr || old_obj == HGDI_ERROR) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  const BOOL blt_ok = ::BitBlt(
      mem_dc.dc, 0, 0, width, height, screen_dc.dc, selected->rect.left, selected->rect.top,
      SRCCOPY);
  const DWORD blt_err = ::GetLastError();
  ::SelectObject(mem_dc.dc, old_obj);

  if (!blt_ok) {
    return FileResult<std::vector<uint8_t>>::Err("failed", Win32Error(blt_err));
  }

  return EncodeBoundedGrayscalePng(
      static_cast<const uint8_t*>(dib_bits),
      width,
      height,
      width * 4,
      max_edge_px,
      max_bytes);
}

}  // namespace keeva::win
