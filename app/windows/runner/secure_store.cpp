#include "secure_store.h"

#include <asyncinfo.h>
#include <bcrypt.h>
#include <ncrypt.h>
#include <roapi.h>
#include <sddl.h>
#include <shlobj.h>
#include <userconsentverifierinterop.h>
#include <windows.security.credentials.ui.h>
#include <winstring.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <cstring>
#include <limits>
#include <set>
#include <utility>

#include "utils.h"
#include "win_com.h"

namespace keeva::win {

namespace {

constexpr uint8_t kEnvelopeMagic[8] = {'K', 'L', 'E', 'N', 'V', '0', '0', '1'};
constexpr uint8_t kPolicyDeviceOnly = 1;
constexpr uint8_t kPolicyWindowsHello = 2;
constexpr size_t kDekBytes = 32;
constexpr size_t kNonceBytes = 12;
constexpr size_t kTagBytes = 16;
constexpr size_t kMaxAccountBytes = 512;
constexpr size_t kMaxEnvelopeFileBytes = 16ULL * 1024ULL * 1024ULL;
constexpr wchar_t kTpmKekName[] = L"Keeva.EnvelopeKek.v1";

std::atomic<uint64_t> g_temp_counter{0};

struct ByteBufferWiper {
  std::vector<uint8_t>* buf = nullptr;
  ~ByteBufferWiper() {
    if (buf != nullptr) {
      SecureWipe(*buf);
    }
  }
};

struct BCryptAlgGuard {
  BCRYPT_ALG_HANDLE handle = nullptr;
  ~BCryptAlgGuard() {
    if (handle != nullptr) {
      ::BCryptCloseAlgorithmProvider(handle, 0);
    }
  }
};

struct BCryptHashGuard {
  BCRYPT_HASH_HANDLE handle = nullptr;
  ~BCryptHashGuard() {
    if (handle != nullptr) {
      ::BCryptDestroyHash(handle);
    }
  }
};

struct BCryptKeyGuard {
  BCRYPT_KEY_HANDLE handle = nullptr;
  ~BCryptKeyGuard() {
    if (handle != nullptr) {
      ::BCryptDestroyKey(handle);
    }
  }
};

struct NCryptObjectGuard {
  NCRYPT_HANDLE handle = 0;
  ~NCryptObjectGuard() {
    if (handle != 0) {
      ::NCryptFreeObject(handle);
    }
  }
};

struct HandleGuard {
  HANDLE handle = INVALID_HANDLE_VALUE;
  ~HandleGuard() {
    if (handle != INVALID_HANDLE_VALUE && handle != nullptr) {
      ::CloseHandle(handle);
    }
  }
};

struct LocalFreeGuard {
  void* ptr = nullptr;
  ~LocalFreeGuard() {
    if (ptr != nullptr) {
      ::LocalFree(ptr);
    }
  }
};

struct HStringGuard {
  HSTRING handle = nullptr;
  ~HStringGuard() {
    if (handle != nullptr) {
      ::WindowsDeleteString(handle);
    }
  }
};

struct RoInitScope {
  HRESULT hr = E_FAIL;
  RoInitScope() { hr = ::RoInitialize(RO_INIT_MULTITHREADED); }
  ~RoInitScope() {
    if (hr == S_OK || hr == S_FALSE) {
      ::RoUninitialize();
    }
  }
  bool ok() const { return SUCCEEDED(hr) || hr == RPC_E_CHANGED_MODE; }
};

std::string TrimAsciiAndSpace(std::string_view input) {
  size_t start = 0;
  while (start < input.size() && static_cast<unsigned char>(input[start]) <= 0x20) {
    ++start;
  }
  size_t end = input.size();
  while (end > start && static_cast<unsigned char>(input[end - 1]) <= 0x20) {
    --end;
  }
  return std::string(input.substr(start, end - start));
}

bool IsValidAccount(std::string_view account) {
  if (account.empty() || account.size() > kMaxAccountBytes) {
    return false;
  }
  for (const char ch : account) {
    if (ch == '\0') {
      return false;
    }
  }
  return true;
}

void AppendU32Le(std::vector<uint8_t>& out, uint32_t value) {
  out.push_back(static_cast<uint8_t>(value & 0xFF));
  out.push_back(static_cast<uint8_t>((value >> 8) & 0xFF));
  out.push_back(static_cast<uint8_t>((value >> 16) & 0xFF));
  out.push_back(static_cast<uint8_t>((value >> 24) & 0xFF));
}

bool ReadU32Le(const std::vector<uint8_t>& data, size_t* offset, uint32_t* out_value) {
  if (*offset + 4 > data.size()) {
    return false;
  }
  const size_t pos = *offset;
  *out_value = static_cast<uint32_t>(data[pos]) |
               (static_cast<uint32_t>(data[pos + 1]) << 8) |
               (static_cast<uint32_t>(data[pos + 2]) << 16) |
               (static_cast<uint32_t>(data[pos + 3]) << 24);
  *offset += 4;
  return true;
}

std::wstring DefaultEnvelopeDirectory() {
  PWSTR raw_local = nullptr;
  const HRESULT hr = ::SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_CREATE, nullptr, &raw_local);
  CoTaskMemGuard mem_guard(raw_local);
  if (FAILED(hr) || raw_local == nullptr) {
    return L"Keeva\\envelopes";
  }
  return std::wstring(raw_local) + L"\\Keeva\\envelopes";
}

FileResult<std::wstring> Sha256HexWide(std::string_view input) {
  BCryptAlgGuard alg;
  NTSTATUS status = ::BCryptOpenAlgorithmProvider(
      &alg.handle, BCRYPT_SHA256_ALGORITHM, nullptr, 0);
  if (status < 0) {
    return FileResult<std::wstring>::Err("failed", HResultError(status));
  }
  BCryptHashGuard hash;
  status = ::BCryptCreateHash(alg.handle, &hash.handle, nullptr, 0, nullptr, 0, 0);
  if (status < 0) {
    return FileResult<std::wstring>::Err("failed", HResultError(status));
  }
  if (!input.empty()) {
    status = ::BCryptHashData(
        hash.handle,
        reinterpret_cast<PUCHAR>(const_cast<char*>(input.data())),
        static_cast<ULONG>(input.size()),
        0);
    if (status < 0) {
      return FileResult<std::wstring>::Err("failed", HResultError(status));
    }
  }
  std::array<uint8_t, 32> digest{};
  status = ::BCryptFinishHash(hash.handle, digest.data(), static_cast<ULONG>(digest.size()), 0);
  if (status < 0) {
    return FileResult<std::wstring>::Err("failed", HResultError(status));
  }
  static constexpr wchar_t kHexDigits[] = L"0123456789abcdef";
  std::wstring out;
  out.reserve(digest.size() * 2);
  for (const uint8_t byte : digest) {
    out.push_back(kHexDigits[(byte >> 4) & 0x0F]);
    out.push_back(kHexDigits[byte & 0x0F]);
  }
  return FileResult<std::wstring>::Ok(std::move(out));
}

bool GenerateRandomBytes(uint8_t* dst, size_t len) {
  if (len == 0) {
    return true;
  }
  const NTSTATUS status = ::BCryptGenRandom(
      nullptr, dst, static_cast<ULONG>(len), BCRYPT_USE_SYSTEM_PREFERRED_RNG);
  return status >= 0;
}

FileResult<bool> Aes256GcmEncrypt(
    const std::vector<uint8_t>& key,
    const std::vector<uint8_t>& nonce,
    const std::vector<uint8_t>& aad,
    const std::vector<uint8_t>& plaintext,
    std::vector<uint8_t>* out_ciphertext,
    std::vector<uint8_t>* out_tag) {
  if (key.size() != kDekBytes || nonce.size() != kNonceBytes ||
      plaintext.size() > static_cast<size_t>(std::numeric_limits<ULONG>::max())) {
    return FileResult<bool>::Err("failed");
  }
  BCryptAlgGuard alg;
  NTSTATUS status = ::BCryptOpenAlgorithmProvider(
      &alg.handle, BCRYPT_AES_ALGORITHM, nullptr, 0);
  if (status < 0) {
    return FileResult<bool>::Err("failed", HResultError(status));
  }
  status = ::BCryptSetProperty(
      alg.handle,
      BCRYPT_CHAINING_MODE,
      reinterpret_cast<PUCHAR>(const_cast<wchar_t*>(BCRYPT_CHAIN_MODE_GCM)),
      static_cast<ULONG>(sizeof(BCRYPT_CHAIN_MODE_GCM)),
      0);
  if (status < 0) {
    return FileResult<bool>::Err("failed", HResultError(status));
  }
  BCryptKeyGuard aes_key;
  status = ::BCryptGenerateSymmetricKey(
      alg.handle,
      &aes_key.handle,
      nullptr,
      0,
      const_cast<PUCHAR>(key.data()),
      static_cast<ULONG>(key.size()),
      0);
  if (status < 0) {
    return FileResult<bool>::Err("failed", HResultError(status));
  }

  out_tag->assign(kTagBytes, 0);
  out_ciphertext->assign(plaintext.size(), 0);
  BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO auth_info;
  BCRYPT_INIT_AUTH_MODE_INFO(auth_info);
  auth_info.pbNonce = const_cast<PUCHAR>(nonce.data());
  auth_info.cbNonce = static_cast<ULONG>(nonce.size());
  auth_info.pbAuthData = aad.empty() ? nullptr : const_cast<PUCHAR>(aad.data());
  auth_info.cbAuthData = static_cast<ULONG>(aad.size());
  auth_info.pbTag = out_tag->data();
  auth_info.cbTag = static_cast<ULONG>(out_tag->size());

  ULONG written = 0;
  status = ::BCryptEncrypt(
      aes_key.handle,
      plaintext.empty() ? nullptr : const_cast<PUCHAR>(plaintext.data()),
      static_cast<ULONG>(plaintext.size()),
      &auth_info,
      nullptr,
      0,
      out_ciphertext->empty() ? nullptr : out_ciphertext->data(),
      static_cast<ULONG>(out_ciphertext->size()),
      &written,
      0);
  if (status < 0 || written != out_ciphertext->size()) {
    SecureWipe(*out_ciphertext);
    SecureWipe(*out_tag);
    return FileResult<bool>::Err("failed", HResultError(status));
  }
  return FileResult<bool>::Ok(true);
}

FileResult<std::vector<uint8_t>> Aes256GcmDecrypt(
    const std::vector<uint8_t>& key,
    const std::vector<uint8_t>& nonce,
    const std::vector<uint8_t>& aad,
    const std::vector<uint8_t>& ciphertext,
    const std::vector<uint8_t>& tag) {
  if (key.size() != kDekBytes || nonce.size() != kNonceBytes || tag.size() != kTagBytes) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  BCryptAlgGuard alg;
  NTSTATUS status = ::BCryptOpenAlgorithmProvider(
      &alg.handle, BCRYPT_AES_ALGORITHM, nullptr, 0);
  if (status < 0) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(status));
  }
  status = ::BCryptSetProperty(
      alg.handle,
      BCRYPT_CHAINING_MODE,
      reinterpret_cast<PUCHAR>(const_cast<wchar_t*>(BCRYPT_CHAIN_MODE_GCM)),
      static_cast<ULONG>(sizeof(BCRYPT_CHAIN_MODE_GCM)),
      0);
  if (status < 0) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(status));
  }
  BCryptKeyGuard aes_key;
  status = ::BCryptGenerateSymmetricKey(
      alg.handle,
      &aes_key.handle,
      nullptr,
      0,
      const_cast<PUCHAR>(key.data()),
      static_cast<ULONG>(key.size()),
      0);
  if (status < 0) {
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(status));
  }

  std::vector<uint8_t> plaintext(ciphertext.size(), 0);
  BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO auth_info;
  BCRYPT_INIT_AUTH_MODE_INFO(auth_info);
  auth_info.pbNonce = const_cast<PUCHAR>(nonce.data());
  auth_info.cbNonce = static_cast<ULONG>(nonce.size());
  auth_info.pbAuthData = aad.empty() ? nullptr : const_cast<PUCHAR>(aad.data());
  auth_info.cbAuthData = static_cast<ULONG>(aad.size());
  auth_info.pbTag = const_cast<PUCHAR>(tag.data());
  auth_info.cbTag = static_cast<ULONG>(tag.size());

  ULONG written = 0;
  status = ::BCryptDecrypt(
      aes_key.handle,
      ciphertext.empty() ? nullptr : const_cast<PUCHAR>(ciphertext.data()),
      static_cast<ULONG>(ciphertext.size()),
      &auth_info,
      nullptr,
      0,
      plaintext.empty() ? nullptr : plaintext.data(),
      static_cast<ULONG>(plaintext.size()),
      &written,
      0);
  if (status < 0) {
    SecureWipe(plaintext);
    return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(status));
  }
  plaintext.resize(written);
  return FileResult<std::vector<uint8_t>>::Ok(std::move(plaintext));
}

FileResult<std::wstring> CurrentUserSidString() {
  HANDLE token_raw = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token_raw)) {
    return FileResult<std::wstring>::Err("failed", Win32Error(::GetLastError()));
  }
  HandleGuard token{token_raw};

  DWORD needed = 0;
  ::GetTokenInformation(token.handle, TokenUser, nullptr, 0, &needed);
  if (needed == 0) {
    return FileResult<std::wstring>::Err("failed", Win32Error(::GetLastError()));
  }
  std::vector<uint8_t> buffer(needed, 0);
  if (!::GetTokenInformation(token.handle, TokenUser, buffer.data(), needed, &needed)) {
    return FileResult<std::wstring>::Err("failed", Win32Error(::GetLastError()));
  }
  const auto* user = reinterpret_cast<const TOKEN_USER*>(buffer.data());
  LPWSTR sid_str = nullptr;
  if (!::ConvertSidToStringSidW(user->User.Sid, &sid_str) || sid_str == nullptr) {
    return FileResult<std::wstring>::Err("failed", Win32Error(::GetLastError()));
  }
  LocalFreeGuard sid_guard{sid_str};
  return FileResult<std::wstring>::Ok(std::wstring(sid_str));
}

bool CreateDirectoryHierarchy(const std::wstring& dir) {
  if (dir.empty()) {
    return false;
  }
  const int res = ::SHCreateDirectoryExW(nullptr, dir.c_str(), nullptr);
  return res == ERROR_SUCCESS || res == ERROR_ALREADY_EXISTS || res == ERROR_FILE_EXISTS;
}

FileResult<bool> EnsureUserOnlyDirectory(const std::wstring& dir) {
  if (!CreateDirectoryHierarchy(dir)) {
    return FileResult<bool>::Err("failed", Win32Error(::GetLastError()));
  }
  auto sid = CurrentUserSidString();
  if (!sid.ok()) {
    return FileResult<bool>::Err("failed", sid.error->system);
  }
  const std::wstring sddl =
      L"D:P(A;OICI;GA;;;" + *sid.value + L")(A;OICI;GA;;;SY)";
  PSECURITY_DESCRIPTOR raw_sd = nullptr;
  if (!::ConvertStringSecurityDescriptorToSecurityDescriptorW(
          sddl.c_str(), SDDL_REVISION_1, &raw_sd, nullptr)) {
    return FileResult<bool>::Err("failed", Win32Error(::GetLastError()));
  }
  LocalFreeGuard sd_guard{raw_sd};

  BOOL dacl_present = FALSE;
  BOOL dacl_defaulted = FALSE;
  PACL dacl = nullptr;
  if (!::GetSecurityDescriptorDacl(raw_sd, &dacl_present, &dacl, &dacl_defaulted) ||
      !dacl_present || dacl == nullptr) {
    return FileResult<bool>::Err("failed", Win32Error(::GetLastError()));
  }
  const BOOL applied = ::SetFileSecurityW(dir.c_str(), DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION, raw_sd);
  if (!applied) {
    // Non-fatal if filesystem (e.g. FAT) lacks ACLs, but still allow NTFS/ReFS success.
    const DWORD err = ::GetLastError();
    if (err != ERROR_NOT_SUPPORTED && err != ERROR_INVALID_FUNCTION) {
      return FileResult<bool>::Err("failed", Win32Error(err));
    }
  }
  return FileResult<bool>::Ok(true);
}

FileResult<bool> AtomicWriteBytes(
    const std::wstring& dir,
    const std::wstring& target_path,
    const std::vector<uint8_t>& data) {
  auto dir_res = EnsureUserOnlyDirectory(dir);
  if (!dir_res.ok()) {
    return dir_res;
  }
  const uint64_t seq = g_temp_counter.fetch_add(1, std::memory_order_relaxed);
  const std::wstring temp_path =
      target_path + L".tmp." + std::to_wstring(::GetCurrentProcessId()) + L"." +
      std::to_wstring(seq);

  HANDLE raw_file = ::CreateFileW(
      temp_path.c_str(),
      GENERIC_WRITE,
      0,
      nullptr,
      CREATE_ALWAYS,
      FILE_ATTRIBUTE_NORMAL,
      nullptr);
  if (raw_file == INVALID_HANDLE_VALUE) {
    return FileResult<bool>::Err("failed", Win32Error(::GetLastError()));
  }
  {
    HandleGuard file{raw_file};
    size_t written_total = 0;
    while (written_total < data.size()) {
      const size_t chunk = std::min<size_t>(data.size() - written_total, 1024 * 1024);
      DWORD written = 0;
      if (!::WriteFile(file.handle, data.data() + written_total, static_cast<DWORD>(chunk),
                       &written, nullptr) ||
          written != chunk) {
        const DWORD err = ::GetLastError();
        file.handle = INVALID_HANDLE_VALUE;
        ::CloseHandle(raw_file);
        ::DeleteFileW(temp_path.c_str());
        return FileResult<bool>::Err("failed", Win32Error(err));
      }
      written_total += written;
    }
    ::FlushFileBuffers(file.handle);
  }
  if (!::MoveFileExW(
          temp_path.c_str(),
          target_path.c_str(),
          MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
    const DWORD err = ::GetLastError();
    ::DeleteFileW(temp_path.c_str());
    return FileResult<bool>::Err("failed", Win32Error(err));
  }
  return FileResult<bool>::Ok(true);
}

FileResult<std::vector<uint8_t>> ReadEnvelopeFile(const std::wstring& path) {
  HANDLE raw = ::CreateFileW(
      path.c_str(),
      GENERIC_READ,
      FILE_SHARE_READ,
      nullptr,
      OPEN_EXISTING,
      FILE_ATTRIBUTE_NORMAL,
      nullptr);
  if (raw == INVALID_HANDLE_VALUE) {
    const DWORD err = ::GetLastError();
    if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) {
      return FileResult<std::vector<uint8_t>>::Err("notFound");
    }
    return FileResult<std::vector<uint8_t>>::Err("failed", Win32Error(err));
  }
  HandleGuard file{raw};
  LARGE_INTEGER size{};
  if (!::GetFileSizeEx(file.handle, &size)) {
    return FileResult<std::vector<uint8_t>>::Err("failed", Win32Error(::GetLastError()));
  }
  if (size.QuadPart < 0 || static_cast<uint64_t>(size.QuadPart) > kMaxEnvelopeFileBytes) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  std::vector<uint8_t> out(static_cast<size_t>(size.QuadPart), 0);
  size_t read_total = 0;
  while (read_total < out.size()) {
    const size_t chunk = std::min<size_t>(out.size() - read_total, 1024 * 1024);
    DWORD read_now = 0;
    if (!::ReadFile(file.handle, out.data() + read_total, static_cast<DWORD>(chunk),
                    &read_now, nullptr) ||
        read_now == 0) {
      SecureWipe(out);
      return FileResult<std::vector<uint8_t>>::Err("failed", Win32Error(::GetLastError()));
    }
    read_total += read_now;
  }
  return FileResult<std::vector<uint8_t>>::Ok(std::move(out));
}

bool ParseEnvelopeHeaderAccount(
    const std::vector<uint8_t>& file_bytes,
    uint8_t* out_policy_byte,
    std::string* out_account,
    size_t* out_body_offset) {
  if (file_bytes.size() < sizeof(kEnvelopeMagic) + 1 + 4) {
    return false;
  }
  if (std::memcmp(file_bytes.data(), kEnvelopeMagic, sizeof(kEnvelopeMagic)) != 0) {
    return false;
  }
  size_t offset = sizeof(kEnvelopeMagic);
  const uint8_t policy_byte = file_bytes[offset++];
  if (policy_byte != kPolicyDeviceOnly && policy_byte != kPolicyWindowsHello) {
    return false;
  }
  uint32_t account_len = 0;
  if (!ReadU32Le(file_bytes, &offset, &account_len) || account_len == 0 ||
      account_len > kMaxAccountBytes || offset + account_len > file_bytes.size()) {
    return false;
  }
  std::string account(
      reinterpret_cast<const char*>(file_bytes.data() + offset), account_len);
  if (!IsValidAccount(account)) {
    return false;
  }
  offset += account_len;
  *out_policy_byte = policy_byte;
  *out_account = std::move(account);
  *out_body_offset = offset;
  return true;
}

class TpmCngKeyWrapper : public KeyWrappingBackend {
 public:
  bool IsAvailable() override {
    NCryptObjectGuard provider;
    const SECURITY_STATUS status =
        ::NCryptOpenStorageProvider(&provider.handle, MS_PLATFORM_CRYPTO_PROVIDER, 0);
    return status == ERROR_SUCCESS && provider.handle != 0;
  }

  FileResult<std::vector<uint8_t>> WrapKey(const std::vector<uint8_t>& dek) override {
    if (dek.empty()) {
      return FileResult<std::vector<uint8_t>>::Err("failed");
    }
    NCryptObjectGuard provider;
    SECURITY_STATUS status =
        ::NCryptOpenStorageProvider(&provider.handle, MS_PLATFORM_CRYPTO_PROVIDER, 0);
    if (status != ERROR_SUCCESS || provider.handle == 0) {
      return FileResult<std::vector<uint8_t>>::Err("unavailable", HResultError(status));
    }

    NCryptObjectGuard key;
    status = ::NCryptOpenKey(provider.handle, &key.handle, kTpmKekName, 0, 0);
    if (status != ERROR_SUCCESS) {
      status = ::NCryptCreatePersistedKey(
          provider.handle, &key.handle, BCRYPT_RSA_ALGORITHM, kTpmKekName, 0, 0);
      if (status != ERROR_SUCCESS) {
        return FileResult<std::vector<uint8_t>>::Err("unavailable", HResultError(status));
      }
      DWORD key_bits = 2048;
      status = ::NCryptSetProperty(
          key.handle,
          NCRYPT_LENGTH_PROPERTY,
          reinterpret_cast<PBYTE>(&key_bits),
          sizeof(key_bits),
          0);
      if (status == ERROR_SUCCESS) {
        DWORD usage = NCRYPT_ALLOW_DECRYPT_FLAG;
        status = ::NCryptSetProperty(
            key.handle,
            NCRYPT_KEY_USAGE_PROPERTY,
            reinterpret_cast<PBYTE>(&usage),
            sizeof(usage),
            0);
      }
      if (status == ERROR_SUCCESS) {
        status = ::NCryptFinalizeKey(key.handle, 0);
      }
      if (status != ERROR_SUCCESS) {
        return FileResult<std::vector<uint8_t>>::Err("unavailable", HResultError(status));
      }
    }

    BCRYPT_OAEP_PADDING_INFO oaep{};
    oaep.pszAlgId = BCRYPT_SHA256_ALGORITHM;
    DWORD wrapped_len = 0;
    status = ::NCryptEncrypt(
        key.handle,
        const_cast<PBYTE>(dek.data()),
        static_cast<DWORD>(dek.size()),
        &oaep,
        nullptr,
        0,
        &wrapped_len,
        NCRYPT_PAD_OAEP_FLAG);
    if (status != ERROR_SUCCESS || wrapped_len == 0) {
      return FileResult<std::vector<uint8_t>>::Err("unavailable", HResultError(status));
    }
    std::vector<uint8_t> wrapped(wrapped_len, 0);
    DWORD actual_len = 0;
    status = ::NCryptEncrypt(
        key.handle,
        const_cast<PBYTE>(dek.data()),
        static_cast<DWORD>(dek.size()),
        &oaep,
        wrapped.data(),
        wrapped_len,
        &actual_len,
        NCRYPT_PAD_OAEP_FLAG);
    if (status != ERROR_SUCCESS) {
      return FileResult<std::vector<uint8_t>>::Err("unavailable", HResultError(status));
    }
    wrapped.resize(actual_len);
    return FileResult<std::vector<uint8_t>>::Ok(std::move(wrapped));
  }

  FileResult<std::vector<uint8_t>> UnwrapKey(const std::vector<uint8_t>& wrapped) override {
    if (wrapped.empty()) {
      return FileResult<std::vector<uint8_t>>::Err("failed");
    }
    NCryptObjectGuard provider;
    SECURITY_STATUS status =
        ::NCryptOpenStorageProvider(&provider.handle, MS_PLATFORM_CRYPTO_PROVIDER, 0);
    if (status != ERROR_SUCCESS || provider.handle == 0) {
      return FileResult<std::vector<uint8_t>>::Err("unavailable", HResultError(status));
    }
    NCryptObjectGuard key;
    status = ::NCryptOpenKey(provider.handle, &key.handle, kTpmKekName, 0, 0);
    if (status != ERROR_SUCCESS || key.handle == 0) {
      return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(status));
    }

    BCRYPT_OAEP_PADDING_INFO oaep{};
    oaep.pszAlgId = BCRYPT_SHA256_ALGORITHM;
    DWORD out_len = 0;
    status = ::NCryptDecrypt(
        key.handle,
        const_cast<PBYTE>(wrapped.data()),
        static_cast<DWORD>(wrapped.size()),
        &oaep,
        nullptr,
        0,
        &out_len,
        NCRYPT_PAD_OAEP_FLAG);
    if (status != ERROR_SUCCESS || out_len == 0) {
      return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(status));
    }
    std::vector<uint8_t> dek(out_len, 0);
    DWORD actual_len = 0;
    status = ::NCryptDecrypt(
        key.handle,
        const_cast<PBYTE>(wrapped.data()),
        static_cast<DWORD>(wrapped.size()),
        &oaep,
        dek.data(),
        out_len,
        &actual_len,
        NCRYPT_PAD_OAEP_FLAG);
    if (status != ERROR_SUCCESS) {
      SecureWipe(dek);
      return FileResult<std::vector<uint8_t>>::Err("failed", HResultError(status));
    }
    dek.resize(actual_len);
    return FileResult<std::vector<uint8_t>>::Ok(std::move(dek));
  }
};

template <typename TOp, typename THandler>
class AsyncOperationWaiter final : public THandler {
 public:
  AsyncOperationWaiter() {
    event_ = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  }
  ~AsyncOperationWaiter() {
    if (event_ != nullptr) {
      ::CloseHandle(event_);
    }
  }

  AsyncOperationWaiter(const AsyncOperationWaiter&) = delete;
  AsyncOperationWaiter& operator=(const AsyncOperationWaiter&) = delete;

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppv) noexcept override {
    if (ppv == nullptr) {
      return E_POINTER;
    }
    if (riid == __uuidof(IUnknown) || riid == __uuidof(THandler)) {
      *ppv = static_cast<THandler*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() noexcept override {
    return refs_.fetch_add(1, std::memory_order_relaxed) + 1;
  }

  ULONG STDMETHODCALLTYPE Release() noexcept override {
    const ULONG next = refs_.fetch_sub(1, std::memory_order_acq_rel) - 1;
    if (next == 0) {
      delete this;
    }
    return next;
  }

  HRESULT STDMETHODCALLTYPE Invoke(TOp*, AsyncStatus) noexcept override {
    if (event_ != nullptr) {
      ::SetEvent(event_);
    }
    return S_OK;
  }

  bool Wait(HANDLE cancel_event = nullptr, bool* cancelled = nullptr) const {
    if (cancelled != nullptr) {
      *cancelled = false;
    }
    if (event_ == nullptr) {
      return false;
    }
    if (cancel_event == nullptr) {
      return ::WaitForSingleObject(event_, INFINITE) == WAIT_OBJECT_0;
    }
    HANDLE handles[2] = {event_, cancel_event};
    const DWORD wait_res = ::WaitForMultipleObjects(2, handles, FALSE, INFINITE);
    if (wait_res == WAIT_OBJECT_0) {
      return true;
    }
    if (wait_res == WAIT_OBJECT_0 + 1 && cancelled != nullptr) {
      *cancelled = true;
    }
    return false;
  }

 private:
  std::atomic<ULONG> refs_{1};
  HANDLE event_ = nullptr;
};

class WinRtHelloVerifier final : public HelloVerifier {
 public:
  void CancelActive() override {
    std::vector<IAsyncInfo*> to_cancel;
    {
      std::lock_guard<std::mutex> lock(active_mutex_);
      for (auto& entry : active_ops_) {
        if (entry.cancel_event != nullptr) {
          ::SetEvent(entry.cancel_event);
        }
        if (entry.async_info != nullptr) {
          entry.async_info->AddRef();
          to_cancel.push_back(entry.async_info);
        }
      }
    }
    for (IAsyncInfo* info : to_cancel) {
      info->Cancel();
      info->Release();
    }
  }
  bool IsAvailable() override {
    RoInitScope ro;
    if (!ro.ok()) {
      return false;
    }
    ComPtr<ABI::Windows::Security::Credentials::UI::IUserConsentVerifierStatics> statics;
    if (!ActivateVerifierStatics(&statics.ptr)) {
      return false;
    }
    ComPtr<__FIAsyncOperation_1_Windows__CSecurity__CCredentials__CUI__CUserConsentVerifierAvailability>
        op;
    HRESULT hr = statics.ptr->CheckAvailabilityAsync(&op.ptr);
    if (FAILED(hr) || op.ptr == nullptr) {
      return false;
    }
    auto* waiter = new AsyncOperationWaiter<
        __FIAsyncOperation_1_Windows__CSecurity__CCredentials__CUI__CUserConsentVerifierAvailability,
        __FIAsyncOperationCompletedHandler_1_Windows__CSecurity__CCredentials__CUI__CUserConsentVerifierAvailability>();
    ComPtr<__FIAsyncOperationCompletedHandler_1_Windows__CSecurity__CCredentials__CUI__CUserConsentVerifierAvailability>
        waiter_guard;
    waiter_guard.ptr = waiter;
    hr = op.ptr->put_Completed(waiter);
    if (FAILED(hr) || !waiter->Wait()) {
      return false;
    }
    ABI::Windows::Security::Credentials::UI::UserConsentVerifierAvailability avail =
        ABI::Windows::Security::Credentials::UI::UserConsentVerifierAvailability_DeviceNotPresent;
    hr = op.ptr->GetResults(&avail);
    return SUCCEEDED(hr) &&
           avail == ABI::Windows::Security::Credentials::UI::UserConsentVerifierAvailability_Available;
  }

  HelloVerifyStatus Verify(HWND owner, std::wstring_view prompt) override {
    return Verify(owner, prompt, nullptr, 0);
  }

  HelloVerifyStatus Verify(
      HWND owner,
      std::wstring_view prompt,
      const std::atomic<uint64_t>* generation,
      uint64_t expected_generation) override {
    if (generation != nullptr &&
        generation->load(std::memory_order_acquire) != expected_generation) {
      return HelloVerifyStatus::kCancelled;
    }
    RoInitScope ro;
    if (!ro.ok()) {
      return HelloVerifyStatus::kUnavailable;
    }
    HStringGuard hprompt;
    HRESULT hr = ::WindowsCreateString(
        prompt.data(), static_cast<UINT32>(prompt.size()), &hprompt.handle);
    if (FAILED(hr) || hprompt.handle == nullptr) {
      return HelloVerifyStatus::kFailed;
    }

    if (generation != nullptr &&
        generation->load(std::memory_order_acquire) != expected_generation) {
      return HelloVerifyStatus::kCancelled;
    }
    ComPtr<__FIAsyncOperation_1_Windows__CSecurity__CCredentials__CUI__CUserConsentVerificationResult>
        op;
    if (owner != nullptr) {
      ComPtr<IUserConsentVerifierInterop> interop;
      HStringGuard class_name;
      const wchar_t* raw_name =
          RuntimeClass_Windows_Security_Credentials_UI_UserConsentVerifier;
      hr = ::WindowsCreateString(
          raw_name, static_cast<UINT32>(std::wcslen(raw_name)), &class_name.handle);
      if (SUCCEEDED(hr) && class_name.handle != nullptr) {
        hr = ::RoGetActivationFactory(class_name.handle, IID_PPV_ARGS(&interop.ptr));
        if (SUCCEEDED(hr) && interop.ptr != nullptr) {
          hr = interop.ptr->RequestVerificationForWindowAsync(
              owner, hprompt.handle, IID_PPV_ARGS(&op.ptr));
        }
      }
    }
    if (op.ptr == nullptr) {
      ComPtr<ABI::Windows::Security::Credentials::UI::IUserConsentVerifierStatics> statics;
      if (!ActivateVerifierStatics(&statics.ptr)) {
        return HelloVerifyStatus::kUnavailable;
      }
      hr = statics.ptr->RequestVerificationAsync(hprompt.handle, &op.ptr);
    }
    if (FAILED(hr) || op.ptr == nullptr) {
      return HelloVerifyStatus::kFailed;
    }

    auto* waiter = new AsyncOperationWaiter<
        __FIAsyncOperation_1_Windows__CSecurity__CCredentials__CUI__CUserConsentVerificationResult,
        __FIAsyncOperationCompletedHandler_1_Windows__CSecurity__CCredentials__CUI__CUserConsentVerificationResult>();
    ComPtr<__FIAsyncOperationCompletedHandler_1_Windows__CSecurity__CCredentials__CUI__CUserConsentVerificationResult>
        waiter_guard;
    waiter_guard.ptr = waiter;

    HANDLE cancel_event = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
    ComPtr<IAsyncInfo> async_info;
    op.ptr->QueryInterface(IID_PPV_ARGS(&async_info.ptr));
    bool cancelled_before_wait = false;
    {
      std::lock_guard<std::mutex> lock(active_mutex_);
      if (generation != nullptr &&
          generation->load(std::memory_order_acquire) != expected_generation) {
        cancelled_before_wait = true;
      } else {
        active_ops_.push_back(ActiveVerify{cancel_event, async_info.ptr});
      }
    }
    if (cancelled_before_wait) {
      if (async_info.ptr != nullptr) {
        async_info.ptr->Cancel();
      }
      if (cancel_event != nullptr) {
        ::CloseHandle(cancel_event);
      }
      return HelloVerifyStatus::kCancelled;
    }
    auto unregister_active = [this, cancel_event]() {
      std::lock_guard<std::mutex> lock(active_mutex_);
      active_ops_.erase(
          std::remove_if(
              active_ops_.begin(),
              active_ops_.end(),
              [cancel_event](const ActiveVerify& entry) {
                return entry.cancel_event == cancel_event;
              }),
          active_ops_.end());
      if (cancel_event != nullptr) {
        ::CloseHandle(cancel_event);
      }
    };

    hr = op.ptr->put_Completed(waiter);
    bool cancelled = false;
    const bool completed = SUCCEEDED(hr) && waiter->Wait(cancel_event, &cancelled);
    unregister_active();
    if (cancelled) {
      return HelloVerifyStatus::kCancelled;
    }
    if (!completed) {
      return HelloVerifyStatus::kFailed;
    }
    ABI::Windows::Security::Credentials::UI::UserConsentVerificationResult result =
        ABI::Windows::Security::Credentials::UI::UserConsentVerificationResult_DeviceNotPresent;
    hr = op.ptr->GetResults(&result);
    if (FAILED(hr)) {
      return HelloVerifyStatus::kFailed;
    }
    using ABI::Windows::Security::Credentials::UI::UserConsentVerificationResult;
    switch (result) {
      case UserConsentVerificationResult::UserConsentVerificationResult_Verified:
        return HelloVerifyStatus::kVerified;
      case UserConsentVerificationResult::UserConsentVerificationResult_Canceled:
        return HelloVerifyStatus::kCancelled;
      case UserConsentVerificationResult::UserConsentVerificationResult_DeviceNotPresent:
      case UserConsentVerificationResult::UserConsentVerificationResult_NotConfiguredForUser:
      case UserConsentVerificationResult::UserConsentVerificationResult_DisabledByPolicy:
      case UserConsentVerificationResult::UserConsentVerificationResult_DeviceBusy:
        return HelloVerifyStatus::kUnavailable;
      case UserConsentVerificationResult::UserConsentVerificationResult_RetriesExhausted:
      default:
        return HelloVerifyStatus::kFailed;
    }
  }

 private:
  struct ActiveVerify {
    HANDLE cancel_event = nullptr;
    IAsyncInfo* async_info = nullptr;
  };

  std::mutex active_mutex_;
  std::vector<ActiveVerify> active_ops_;

  static bool ActivateVerifierStatics(
      ABI::Windows::Security::Credentials::UI::IUserConsentVerifierStatics** out) {
    HStringGuard class_name;
    const wchar_t* raw_name =
        RuntimeClass_Windows_Security_Credentials_UI_UserConsentVerifier;
    HRESULT hr = ::WindowsCreateString(
        raw_name, static_cast<UINT32>(std::wcslen(raw_name)), &class_name.handle);
    if (FAILED(hr) || class_name.handle == nullptr) {
      return false;
    }
    hr = ::RoGetActivationFactory(class_name.handle, IID_PPV_ARGS(out));
    return SUCCEEDED(hr) && *out != nullptr;
  }
};

FileResult<bool> MapHelloStatusToResult(HelloVerifyStatus status) {
  switch (status) {
    case HelloVerifyStatus::kVerified:
      return FileResult<bool>::Ok(true);
    case HelloVerifyStatus::kCancelled:
      return FileResult<bool>::Err("cancelled");
    case HelloVerifyStatus::kUnavailable:
      return FileResult<bool>::Err("unavailable");
    case HelloVerifyStatus::kFailed:
      return FileResult<bool>::Err("failed");
  }
  return FileResult<bool>::Err("failed");
}

}  // namespace

std::unique_ptr<KeyWrappingBackend> CreateTpmKeyWrapper() {
  return std::make_unique<TpmCngKeyWrapper>();
}

std::unique_ptr<HelloVerifier> CreateWinRtHelloVerifier() {
  return std::make_unique<WinRtHelloVerifier>();
}

WindowsSecureStore::WindowsSecureStore(
    std::wstring directory,
    std::unique_ptr<KeyWrappingBackend> wrapper,
    std::unique_ptr<HelloVerifier> hello)
    : directory_(std::move(directory)),
      wrapper_(std::move(wrapper)),
      hello_(std::move(hello)) {}

std::shared_ptr<WindowsSecureStore> WindowsSecureStore::CreateDefault() {
  return std::make_shared<WindowsSecureStore>(
      DefaultEnvelopeDirectory(),
      CreateTpmKeyWrapper(),
      CreateWinRtHelloVerifier());
}

std::wstring WindowsSecureStore::EnvelopePathForAccount(std::string_view account) const {
  auto hashed = Sha256HexWide(account);
  if (!hashed.ok()) {
    return {};
  }
  return directory_ + L"\\" + *hashed.value + L".env";
}

std::string WindowsSecureStore::BiometricCapability() {
  if (!wrapper_ || !hello_) {
    return "unavailable";
  }
  if (wrapper_->IsAvailable() && hello_->IsAvailable()) {
    return "windowsHello";
  }
  return "unavailable";
}

FileResult<bool> WindowsSecureStore::Put(
    HWND owner,
    std::string_view account,
    const std::vector<uint8_t>& bytes,
    std::string_view policy,
    std::string_view prompt,
    std::optional<uint64_t> expected_auth_generation) {
  if (!IsValidAccount(account)) {
    return FileResult<bool>::Err("invalidArgument");
  }
  uint8_t policy_byte = 0;
  if (policy == "whenUnlockedThisDeviceOnly") {
    policy_byte = kPolicyDeviceOnly;
  } else if (policy == "windowsHello") {
    policy_byte = kPolicyWindowsHello;
  } else {
    return FileResult<bool>::Err("unavailable");
  }

  const std::string trimmed_prompt = TrimAsciiAndSpace(prompt);
  if (policy_byte == kPolicyWindowsHello && trimmed_prompt.empty()) {
    return FileResult<bool>::Err("invalidArgument");
  }
  if (!wrapper_ || !wrapper_->IsAvailable()) {
    return FileResult<bool>::Err("unavailable");
  }
  if (policy_byte == kPolicyWindowsHello) {
    if (!hello_ || !hello_->IsAvailable()) {
      return FileResult<bool>::Err("unavailable");
    }
    auto wide_prompt = Utf16FromUtf8(trimmed_prompt);
    if (!wide_prompt.has_value()) {
      return FileResult<bool>::Err("invalidArgument");
    }
    const uint64_t expected_gen = expected_auth_generation.value_or(
        auth_generation_.load(std::memory_order_acquire));
    const std::atomic<uint64_t>* gen_ptr =
        expected_auth_generation.has_value() ? &auth_generation_ : nullptr;
    if (gen_ptr != nullptr &&
        gen_ptr->load(std::memory_order_acquire) != expected_gen) {
      return FileResult<bool>::Err("cancelled");
    }
    auto verified = MapHelloStatusToResult(
        hello_->Verify(owner, *wide_prompt, gen_ptr, expected_gen));
    if (!verified.ok()) {
      return verified;
    }
  }

  std::vector<uint8_t> dek(kDekBytes, 0);
  ByteBufferWiper dek_wiper{&dek};
  std::vector<uint8_t> nonce(kNonceBytes, 0);
  if (!GenerateRandomBytes(dek.data(), dek.size()) ||
      !GenerateRandomBytes(nonce.data(), nonce.size())) {
    return FileResult<bool>::Err("failed");
  }

  auto wrapped = wrapper_->WrapKey(dek);
  if (!wrapped.ok()) {
    return FileResult<bool>::Err(wrapped.error->code, wrapped.error->system);
  }

  std::vector<uint8_t> aad;
  aad.reserve(sizeof(kEnvelopeMagic) + 1 + 4 + account.size());
  aad.insert(aad.end(), std::begin(kEnvelopeMagic), std::end(kEnvelopeMagic));
  aad.push_back(policy_byte);
  AppendU32Le(aad, static_cast<uint32_t>(account.size()));
  aad.insert(aad.end(), account.begin(), account.end());

  std::vector<uint8_t> ciphertext;
  std::vector<uint8_t> tag;
  ByteBufferWiper ct_wiper{&ciphertext};
  auto enc = Aes256GcmEncrypt(dek, nonce, aad, bytes, &ciphertext, &tag);
  if (!enc.ok()) {
    return FileResult<bool>::Err(enc.error->code, enc.error->system);
  }

  std::vector<uint8_t> envelope;
  ByteBufferWiper env_wiper{&envelope};
  envelope.reserve(
      aad.size() + 4 + wrapped.value->size() + nonce.size() + tag.size() + 4 + ciphertext.size());
  envelope.insert(envelope.end(), aad.begin(), aad.end());
  AppendU32Le(envelope, static_cast<uint32_t>(wrapped.value->size()));
  envelope.insert(envelope.end(), wrapped.value->begin(), wrapped.value->end());
  envelope.insert(envelope.end(), nonce.begin(), nonce.end());
  envelope.insert(envelope.end(), tag.begin(), tag.end());
  AppendU32Le(envelope, static_cast<uint32_t>(ciphertext.size()));
  envelope.insert(envelope.end(), ciphertext.begin(), ciphertext.end());

  const std::wstring target_path = EnvelopePathForAccount(account);
  if (target_path.empty()) {
    return FileResult<bool>::Err("failed");
  }
  std::lock_guard<std::mutex> lock(io_mutex_);
  return AtomicWriteBytes(directory_, target_path, envelope);
}

FileResult<std::vector<uint8_t>> WindowsSecureStore::Get(
    HWND owner,
    std::string_view account,
    std::string_view prompt,
    std::optional<uint64_t> expected_auth_generation) {
  if (!IsValidAccount(account)) {
    return FileResult<std::vector<uint8_t>>::Err("invalidArgument");
  }
  const std::wstring target_path = EnvelopePathForAccount(account);
  if (target_path.empty()) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  FileResult<std::vector<uint8_t>> raw_res = FileResult<std::vector<uint8_t>>::Err("failed");
  {
    std::lock_guard<std::mutex> lock(io_mutex_);
    raw_res = ReadEnvelopeFile(target_path);
  }
  if (!raw_res.ok()) {
    return raw_res;
  }
  ByteBufferWiper raw_wiper{&*raw_res.value};
  const auto& raw = *raw_res.value;

  uint8_t policy_byte = 0;
  std::string header_account;
  size_t offset = 0;
  if (!ParseEnvelopeHeaderAccount(raw, &policy_byte, &header_account, &offset) ||
      header_account != account) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  const std::vector<uint8_t> aad(raw.begin(), raw.begin() + static_cast<ptrdiff_t>(offset));

  uint32_t wrapped_len = 0;
  if (!ReadU32Le(raw, &offset, &wrapped_len) || wrapped_len == 0 ||
      offset + wrapped_len + kNonceBytes + kTagBytes + 4 > raw.size()) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  const std::vector<uint8_t> wrapped_dek(
      raw.begin() + static_cast<ptrdiff_t>(offset),
      raw.begin() + static_cast<ptrdiff_t>(offset + wrapped_len));
  offset += wrapped_len;

  const std::vector<uint8_t> nonce(
      raw.begin() + static_cast<ptrdiff_t>(offset),
      raw.begin() + static_cast<ptrdiff_t>(offset + kNonceBytes));
  offset += kNonceBytes;

  const std::vector<uint8_t> tag(
      raw.begin() + static_cast<ptrdiff_t>(offset),
      raw.begin() + static_cast<ptrdiff_t>(offset + kTagBytes));
  offset += kTagBytes;

  uint32_t ct_len = 0;
  if (!ReadU32Le(raw, &offset, &ct_len) || offset + ct_len != raw.size()) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  const std::vector<uint8_t> ciphertext(
      raw.begin() + static_cast<ptrdiff_t>(offset), raw.end());

  if (policy_byte == kPolicyWindowsHello) {
    const std::string trimmed_prompt = TrimAsciiAndSpace(prompt);
    if (trimmed_prompt.empty()) {
      return FileResult<std::vector<uint8_t>>::Err("unavailable");
    }
    if (!hello_) {
      return FileResult<std::vector<uint8_t>>::Err("unavailable");
    }
    auto wide_prompt = Utf16FromUtf8(trimmed_prompt);
    if (!wide_prompt.has_value()) {
      return FileResult<std::vector<uint8_t>>::Err("invalidArgument");
    }
    const uint64_t expected_gen = expected_auth_generation.value_or(
        auth_generation_.load(std::memory_order_acquire));
    const std::atomic<uint64_t>* gen_ptr =
        expected_auth_generation.has_value() ? &auth_generation_ : nullptr;
    if (gen_ptr != nullptr &&
        gen_ptr->load(std::memory_order_acquire) != expected_gen) {
      return FileResult<std::vector<uint8_t>>::Err("cancelled");
    }
    auto verified = MapHelloStatusToResult(
        hello_->Verify(owner, *wide_prompt, gen_ptr, expected_gen));
    if (!verified.ok()) {
      return FileResult<std::vector<uint8_t>>::Err(verified.error->code, verified.error->system);
    }
  }

  if (!wrapper_) {
    return FileResult<std::vector<uint8_t>>::Err("unavailable");
  }
  auto dek = wrapper_->UnwrapKey(wrapped_dek);
  if (!dek.ok()) {
    return FileResult<std::vector<uint8_t>>::Err(dek.error->code, dek.error->system);
  }
  ByteBufferWiper dek_wiper{&*dek.value};
  return Aes256GcmDecrypt(*dek.value, nonce, aad, ciphertext, tag);
}

FileResult<bool> WindowsSecureStore::Delete(std::string_view account) {
  if (!IsValidAccount(account)) {
    return FileResult<bool>::Err("invalidArgument");
  }
  const std::wstring target_path = EnvelopePathForAccount(account);
  if (target_path.empty()) {
    return FileResult<bool>::Err("failed");
  }
  std::lock_guard<std::mutex> lock(io_mutex_);
  if (!::DeleteFileW(target_path.c_str())) {
    const DWORD err = ::GetLastError();
    if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) {
      return FileResult<bool>::Ok(true);
    }
    return FileResult<bool>::Err("failed", Win32Error(err));
  }
  return FileResult<bool>::Ok(true);
}

uint64_t WindowsSecureStore::CurrentAuthGeneration() const {
  return auth_generation_.load(std::memory_order_acquire);
}

void WindowsSecureStore::CancelPendingAuth() {
  auth_generation_.fetch_add(1, std::memory_order_acq_rel);
  if (hello_) {
    hello_->CancelActive();
  }
}

FileResult<std::vector<std::string>> WindowsSecureStore::List() {
  std::lock_guard<std::mutex> lock(io_mutex_);
  const DWORD attrs = ::GetFileAttributesW(directory_.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES) {
    const DWORD err = ::GetLastError();
    if (err == ERROR_FILE_NOT_FOUND || err == ERROR_PATH_NOT_FOUND) {
      return FileResult<std::vector<std::string>>::Ok({});
    }
    return FileResult<std::vector<std::string>>::Err("failed", Win32Error(err));
  }
  if ((attrs & FILE_ATTRIBUTE_DIRECTORY) == 0) {
    return FileResult<std::vector<std::string>>::Err("failed");
  }

  const std::wstring pattern = directory_ + L"\\*.env";
  WIN32_FIND_DATAW find_data{};
  HANDLE raw_find = ::FindFirstFileW(pattern.c_str(), &find_data);
  if (raw_find == INVALID_HANDLE_VALUE) {
    const DWORD err = ::GetLastError();
    if (err == ERROR_FILE_NOT_FOUND) {
      return FileResult<std::vector<std::string>>::Ok({});
    }
    return FileResult<std::vector<std::string>>::Err("failed", Win32Error(err));
  }

  std::set<std::string> accounts;
  do {
    if ((find_data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
      continue;
    }
    const std::wstring path = directory_ + L"\\" + find_data.cFileName;
    auto file_res = ReadEnvelopeFile(path);
    if (!file_res.ok()) {
      continue;
    }
    ByteBufferWiper wiper{&*file_res.value};
    uint8_t policy_byte = 0;
    std::string account;
    size_t body_offset = 0;
    if (ParseEnvelopeHeaderAccount(*file_res.value, &policy_byte, &account, &body_offset)) {
      accounts.insert(std::move(account));
    }
  } while (::FindNextFileW(raw_find, &find_data) != FALSE);
  ::FindClose(raw_find);

  return FileResult<std::vector<std::string>>::Ok(
      std::vector<std::string>(accounts.begin(), accounts.end()));
}

}  // namespace keeva::win
