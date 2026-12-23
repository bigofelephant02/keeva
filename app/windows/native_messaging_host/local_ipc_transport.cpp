#include "local_ipc_transport.h"

#include <bcrypt.h>
#include <sddl.h>
#include <softpub.h>
#include <wincrypt.h>
#include <wintrust.h>

#include <algorithm>
#include <array>
#include <cstring>
#include <utility>

#include "utils.h"

namespace keeva::win {

namespace {

struct HandleGuard {
  HANDLE handle = nullptr;
  ~HandleGuard() {
    if (handle != nullptr && handle != INVALID_HANDLE_VALUE) {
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

struct CertStoreGuard {
  HCERTSTORE store = nullptr;
  ~CertStoreGuard() {
    if (store != nullptr) {
      ::CertCloseStore(store, 0);
    }
  }
};

struct CryptMsgGuard {
  HCRYPTMSG msg = nullptr;
  ~CryptMsgGuard() {
    if (msg != nullptr) {
      ::CryptMsgClose(msg);
    }
  }
};

struct CertContextGuard {
  PCCERT_CONTEXT ctx = nullptr;
  ~CertContextGuard() {
    if (ctx != nullptr) {
      ::CertFreeCertificateContext(ctx);
    }
  }
};

struct ByteBufferWiper {
  std::vector<uint8_t>* buf = nullptr;
  ~ByteBufferWiper() {
    if (buf != nullptr) {
      SecureWipe(*buf);
    }
  }
};

FileResult<std::vector<uint8_t>> ProcessTokenUserSidBytes(HANDLE process_handle) {
  HANDLE raw_token = nullptr;
  if (!::OpenProcessToken(process_handle, TOKEN_QUERY, &raw_token)) {
    return FileResult<std::vector<uint8_t>>::Err("permissionDenied", Win32Error(::GetLastError()));
  }
  HandleGuard token{raw_token};

  DWORD needed = 0;
  ::GetTokenInformation(token.handle, TokenUser, nullptr, 0, &needed);
  if (needed == 0) {
    return FileResult<std::vector<uint8_t>>::Err("permissionDenied", Win32Error(::GetLastError()));
  }
  std::vector<uint8_t> info(needed, 0);
  if (!::GetTokenInformation(token.handle, TokenUser, info.data(), needed, &needed)) {
    return FileResult<std::vector<uint8_t>>::Err("permissionDenied", Win32Error(::GetLastError()));
  }
  const auto* user = reinterpret_cast<const TOKEN_USER*>(info.data());
  if (user->User.Sid == nullptr || !::IsValidSid(user->User.Sid)) {
    return FileResult<std::vector<uint8_t>>::Err("permissionDenied");
  }
  const DWORD sid_len = ::GetLengthSid(user->User.Sid);
  std::vector<uint8_t> sid_copy(sid_len, 0);
  if (!::CopySid(sid_len, sid_copy.data(), user->User.Sid)) {
    return FileResult<std::vector<uint8_t>>::Err("permissionDenied", Win32Error(::GetLastError()));
  }
  return FileResult<std::vector<uint8_t>>::Ok(std::move(sid_copy));
}

FileResult<std::wstring> CurrentUserSidWide() {
  auto sid_bytes = ProcessTokenUserSidBytes(::GetCurrentProcess());
  if (!sid_bytes.ok()) {
    return FileResult<std::wstring>::Err(sid_bytes.error->code, sid_bytes.error->system);
  }
  LPWSTR sid_str = nullptr;
  if (!::ConvertSidToStringSidW(sid_bytes.value->data(), &sid_str) || sid_str == nullptr) {
    return FileResult<std::wstring>::Err("permissionDenied", Win32Error(::GetLastError()));
  }
  LocalFreeGuard guard{sid_str};
  return FileResult<std::wstring>::Ok(std::wstring(sid_str));
}

FileResult<std::wstring> Sha256PrefixHex32(std::string_view input) {
  BCryptAlgGuard alg;
  NTSTATUS status = ::BCryptOpenAlgorithmProvider(
      &alg.handle, BCRYPT_SHA256_ALGORITHM, nullptr, 0);
  if (status < 0) {
    return FileResult<std::wstring>::Err("io", HResultError(status));
  }
  BCryptHashGuard hash;
  status = ::BCryptCreateHash(alg.handle, &hash.handle, nullptr, 0, nullptr, 0, 0);
  if (status < 0) {
    return FileResult<std::wstring>::Err("io", HResultError(status));
  }
  if (!input.empty()) {
    status = ::BCryptHashData(
        hash.handle,
        reinterpret_cast<PUCHAR>(const_cast<char*>(input.data())),
        static_cast<ULONG>(input.size()),
        0);
    if (status < 0) {
      return FileResult<std::wstring>::Err("io", HResultError(status));
    }
  }
  std::array<uint8_t, 32> digest{};
  status = ::BCryptFinishHash(hash.handle, digest.data(), static_cast<ULONG>(digest.size()), 0);
  if (status < 0) {
    return FileResult<std::wstring>::Err("io", HResultError(status));
  }
  static constexpr wchar_t kHex[] = L"0123456789abcdef";
  std::wstring out;
  out.reserve(32);
  for (size_t i = 0; i < 16; ++i) {
    out.push_back(kHex[(digest[i] >> 4) & 0x0F]);
    out.push_back(kHex[digest[i] & 0x0F]);
  }
  return FileResult<std::wstring>::Ok(std::move(out));
}

bool EqualsIgnoreCaseAscii(std::wstring_view a, std::wstring_view b) {
  if (a.size() != b.size()) {
    return false;
  }
  return ::CompareStringOrdinal(
             a.data(), static_cast<int>(a.size()), b.data(), static_cast<int>(b.size()), TRUE) ==
         CSTR_EQUAL;
}

std::pair<std::wstring_view, std::wstring_view> SplitParentAndName(std::wstring_view path) {
  const size_t pos = path.find_last_of(L"\\/");
  if (pos == std::wstring_view::npos) {
    return {L"", path};
  }
  return {path.substr(0, pos), path.substr(pos + 1)};
}

std::optional<std::wstring> QueryProcessImagePath(HANDLE process_handle) {
  std::wstring buffer(MAX_PATH, L'\0');
  for (;;) {
    DWORD size = static_cast<DWORD>(buffer.size());
    if (::QueryFullProcessImageNameW(process_handle, 0, buffer.data(), &size)) {
      buffer.resize(size);
      return buffer;
    }
    if (::GetLastError() != ERROR_INSUFFICIENT_BUFFER || buffer.size() >= 32768) {
      return std::nullopt;
    }
    buffer.resize(buffer.size() * 2, L'\0');
  }
}

std::optional<std::string> ExtractEmbeddedLeafSha1Hex(const std::wstring& exe_path) {
  DWORD encoding = 0;
  DWORD content_type = 0;
  DWORD format_type = 0;
  CertStoreGuard store;
  CryptMsgGuard msg;
  if (!::CryptQueryObject(
          CERT_QUERY_OBJECT_FILE,
          exe_path.c_str(),
          CERT_QUERY_CONTENT_FLAG_PKCS7_SIGNED_EMBED,
          CERT_QUERY_FORMAT_FLAG_BINARY,
          0,
          &encoding,
          &content_type,
          &format_type,
          &store.store,
          &msg.msg,
          nullptr)) {
    return std::nullopt;
  }

  DWORD signer_size = 0;
  if (!::CryptMsgGetParam(msg.msg, CMSG_SIGNER_INFO_PARAM, 0, nullptr, &signer_size) ||
      signer_size == 0) {
    return std::nullopt;
  }
  std::vector<uint8_t> signer_buf(signer_size, 0);
  if (!::CryptMsgGetParam(
          msg.msg, CMSG_SIGNER_INFO_PARAM, 0, signer_buf.data(), &signer_size)) {
    return std::nullopt;
  }
  const auto* signer = reinterpret_cast<const CMSG_SIGNER_INFO*>(signer_buf.data());
  CERT_INFO query_info{};
  query_info.Issuer = signer->Issuer;
  query_info.SerialNumber = signer->SerialNumber;

  CertContextGuard cert;
  cert.ctx = ::CertFindCertificateInStore(
      store.store,
      X509_ASN_ENCODING | PKCS_7_ASN_ENCODING,
      0,
      CERT_FIND_SUBJECT_CERT,
      &query_info,
      nullptr);
  if (cert.ctx == nullptr) {
    return std::nullopt;
  }

  std::array<uint8_t, 20> sha1{};
  DWORD sha1_size = static_cast<DWORD>(sha1.size());
  if (!::CertGetCertificateContextProperty(
          cert.ctx, CERT_SHA1_HASH_PROP_ID, sha1.data(), &sha1_size) ||
      sha1_size != sha1.size()) {
    return std::nullopt;
  }

  static constexpr char kHex[] = "0123456789abcdef";
  std::string out;
  out.reserve(40);
  for (const uint8_t b : sha1) {
    out.push_back(kHex[(b >> 4) & 0x0F]);
    out.push_back(kHex[b & 0x0F]);
  }
  return out;
}

bool VerifyAuthenticodeSignature(const std::wstring& exe_path) {
  WINTRUST_FILE_INFO file_info{};
  file_info.cbStruct = sizeof(file_info);
  file_info.pcwszFilePath = exe_path.c_str();

  WINTRUST_DATA data{};
  data.cbStruct = sizeof(data);
  data.dwUIChoice = WTD_UI_NONE;
  data.fdwRevocationChecks = WTD_REVOKE_NONE;
  data.dwUnionChoice = WTD_CHOICE_FILE;
  data.pFile = &file_info;
  data.dwStateAction = WTD_STATEACTION_VERIFY;

  GUID action = WINTRUST_ACTION_GENERIC_VERIFY_V2;
  const LONG status = ::WinVerifyTrust(nullptr, &action, &data);

  data.dwStateAction = WTD_STATEACTION_CLOSE;
  ::WinVerifyTrust(nullptr, &action, &data);
  return status == ERROR_SUCCESS;
}

bool WaitOverlappedResult(
    HANDLE pipe, OVERLAPPED* ov, DWORD* transferred, DWORD timeout_ms, HANDLE stop_event,
    bool* out_cancelled, DWORD* out_error) {
  *out_cancelled = false;
  *out_error = ERROR_SUCCESS;

  DWORD wait_res = WAIT_FAILED;
  if (stop_event != nullptr) {
    HANDLE handles[2] = {ov->hEvent, stop_event};
    wait_res = ::WaitForMultipleObjects(2, handles, FALSE, timeout_ms);
    if (wait_res == WAIT_OBJECT_0 + 1) {
      ::CancelIoEx(pipe, ov);
      ::GetOverlappedResult(pipe, ov, transferred, TRUE);
      *out_cancelled = true;
      return false;
    }
  } else {
    wait_res = ::WaitForSingleObject(ov->hEvent, timeout_ms);
  }

  if (wait_res != WAIT_OBJECT_0) {
    ::CancelIoEx(pipe, ov);
    ::GetOverlappedResult(pipe, ov, transferred, TRUE);
    *out_error = wait_res == WAIT_TIMEOUT ? WAIT_TIMEOUT : ::GetLastError();
    return false;
  }

  if (!::GetOverlappedResult(pipe, ov, transferred, TRUE)) {
    const DWORD err = ::GetLastError();
    if (err == ERROR_OPERATION_ABORTED) {
      *out_cancelled = true;
    } else {
      *out_error = err;
    }
    return false;
  }
  return true;
}

FrameReadStatus ReadOverlappedExact(
    HANDLE pipe, uint8_t* dst, size_t len, HANDLE stop_event, bool eof_allowed_at_zero) {
  size_t offset = 0;
  while (offset < len) {
    HandleGuard io_event{::CreateEventW(nullptr, TRUE, FALSE, nullptr)};
    if (io_event.handle == nullptr) {
      return FrameReadStatus::kIoError;
    }
    OVERLAPPED ov{};
    ov.hEvent = io_event.handle;
    const DWORD chunk = static_cast<DWORD>(len - offset);
    DWORD read_now = 0;
    const BOOL ok = ::ReadFile(pipe, dst + offset, chunk, &read_now, &ov);
    if (!ok) {
      const DWORD err = ::GetLastError();
      if (err == ERROR_IO_PENDING) {
        bool cancelled = false;
        DWORD wait_err = ERROR_SUCCESS;
        if (!WaitOverlappedResult(
                pipe, &ov, &read_now, INFINITE, stop_event, &cancelled, &wait_err)) {
          if (cancelled) {
            return FrameReadStatus::kCancelled;
          }
          if (wait_err == ERROR_BROKEN_PIPE || wait_err == ERROR_HANDLE_EOF ||
              wait_err == ERROR_PIPE_NOT_CONNECTED) {
            return (eof_allowed_at_zero && offset == 0) ? FrameReadStatus::kEof
                                                        : FrameReadStatus::kProtocolError;
          }
          return FrameReadStatus::kIoError;
        }
      } else if (err == ERROR_BROKEN_PIPE || err == ERROR_HANDLE_EOF ||
                 err == ERROR_PIPE_NOT_CONNECTED) {
        return (eof_allowed_at_zero && offset == 0) ? FrameReadStatus::kEof
                                                    : FrameReadStatus::kProtocolError;
      } else if (err == ERROR_OPERATION_ABORTED) {
        return FrameReadStatus::kCancelled;
      } else {
        return FrameReadStatus::kIoError;
      }
    }
    if (read_now == 0) {
      return (eof_allowed_at_zero && offset == 0) ? FrameReadStatus::kEof
                                                  : FrameReadStatus::kProtocolError;
    }
    offset += read_now;
  }
  return FrameReadStatus::kOk;
}

bool WriteOverlappedAll(
    HANDLE pipe, const uint8_t* data, size_t len, DWORD timeout_ms, HANDLE stop_event,
    DWORD* out_error) {
  size_t offset = 0;
  while (offset < len) {
    HandleGuard io_event{::CreateEventW(nullptr, TRUE, FALSE, nullptr)};
    if (io_event.handle == nullptr) {
      *out_error = ::GetLastError();
      return false;
    }
    OVERLAPPED ov{};
    ov.hEvent = io_event.handle;
    const DWORD chunk = static_cast<DWORD>(len - offset);
    DWORD written_now = 0;
    const BOOL ok = ::WriteFile(pipe, data + offset, chunk, &written_now, &ov);
    if (!ok) {
      const DWORD err = ::GetLastError();
      if (err == ERROR_IO_PENDING) {
        bool cancelled = false;
        DWORD wait_err = ERROR_SUCCESS;
        if (!WaitOverlappedResult(
                pipe, &ov, &written_now, timeout_ms, stop_event, &cancelled, &wait_err)) {
          *out_error = cancelled ? ERROR_OPERATION_ABORTED : wait_err;
          return false;
        }
      } else {
        *out_error = err;
        return false;
      }
    }
    if (written_now == 0) {
      *out_error = ERROR_BROKEN_PIPE;
      return false;
    }
    offset += written_now;
  }
  return true;
}

FrameReadStatus ReadSyncExact(
    HANDLE handle, uint8_t* dst, size_t len, bool eof_allowed_at_zero) {
  size_t offset = 0;
  while (offset < len) {
    DWORD read_now = 0;
    const BOOL ok = ::ReadFile(
        handle, dst + offset, static_cast<DWORD>(len - offset), &read_now, nullptr);
    if (!ok) {
      const DWORD err = ::GetLastError();
      if (err == ERROR_BROKEN_PIPE || err == ERROR_HANDLE_EOF) {
        return (eof_allowed_at_zero && offset == 0) ? FrameReadStatus::kEof
                                                    : FrameReadStatus::kProtocolError;
      }
      return FrameReadStatus::kIoError;
    }
    if (read_now == 0) {
      return (eof_allowed_at_zero && offset == 0) ? FrameReadStatus::kEof
                                                  : FrameReadStatus::kProtocolError;
    }
    offset += read_now;
  }
  return FrameReadStatus::kOk;
}

}  // namespace

bool IsHostLaunchCommand(const std::vector<uint8_t>& frame) {
  const std::string text(frame.begin(), frame.end());
  size_t offset = 0;
  const auto consume = [&](std::string_view token) {
    while (offset < text.size() &&
           (text[offset] == ' ' || text[offset] == '\t' || text[offset] == '\r' || text[offset] == '\n')) {
      ++offset;
    }
    if (text.compare(offset, token.size(), token) != 0) {
      return false;
    }
    offset += token.size();
    return true;
  };
  const auto version = [&]() { return consume("\"v\"") && consume(":") && consume("1"); };
  const auto kind = [&]() { return consume("\"kind\"") && consume(":") && consume("\"launch\""); };
  if (!consume("{")) {
    return false;
  }
  const size_t start = offset;
  bool fields = version() && consume(",") && kind();
  if (!fields) {
    offset = start;
    fields = kind() && consume(",") && version();
  }
  return fields && consume("}") && consume("") && offset == text.size();
}

std::vector<uint8_t> EncodeHostStatusFrame(std::string_view reason) {
  if (reason != "ready" && reason != "appNotRunning" &&
      reason != "serviceDisabled" && reason != "launchFailed") {
    return {};
  }
  std::string packet = "{\"v\":1,\"kind\":\"hostStatus\",\"reason\":\"";
  packet.append(reason);
  packet.append("\"}");
  return std::vector<uint8_t>(packet.begin(), packet.end());
}

std::optional<std::wstring> ResolveSiblingAppExecutablePath(const std::wstring& self_exe_path) {
  const auto [parent, name] = SplitParentAndName(self_exe_path);
  if (parent.empty() || !EqualsIgnoreCaseAscii(name, L"KeevaNativeMessagingHost.exe")) {
    return std::nullopt;
  }
  return std::wstring(parent) + L"\\Keeva.exe";
}

bool VerifySiblingAppExecutableForLaunch(
    const std::wstring& self_exe_path, const std::wstring& app_exe_path) {
  const DWORD attributes = ::GetFileAttributesW(app_exe_path.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES || (attributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
    return false;
  }
  const auto self_sha1 = ExtractEmbeddedLeafSha1Hex(self_exe_path);
  std::optional<std::string> app_sha1;
  bool trusted = false;
  if (self_sha1.has_value()) {
    app_sha1 = ExtractEmbeddedLeafSha1Hex(app_exe_path);
    trusted = app_sha1.has_value() && VerifyAuthenticodeSignature(app_exe_path);
  }
  return VerifyPeerIdentityFields(
      self_exe_path, app_exe_path, LocalIpcPeerRole::kApp, self_sha1, app_sha1, trusted);
}

bool IsKeevaAppRunning(const wchar_t* mutex_name) {
  HandleGuard mutex{::OpenMutexW(SYNCHRONIZE, FALSE, mutex_name)};
  return mutex.handle != nullptr || ::GetLastError() == ERROR_ACCESS_DENIED;
}

std::optional<std::wstring> QueryCurrentProcessImagePath() {
  return QueryProcessImagePath(::GetCurrentProcess());
}

bool ValidateLocalIpcEndpoint(std::string_view endpoint) {
  if (endpoint.empty() || endpoint == "." || endpoint == ".." || endpoint.size() > 128) {
    return false;
  }
  for (const unsigned char ch : endpoint) {
    if (ch <= 0x1F || ch == 0x7F || ch == '/' || ch == '\\') {
      return false;
    }
  }
  return true;
}

FileResult<std::wstring> ResolveNamedPipePath(std::string_view endpoint) {
  if (!ValidateLocalIpcEndpoint(endpoint)) {
    return FileResult<std::wstring>::Err("invalidReference");
  }
  auto sid = CurrentUserSidWide();
  if (!sid.ok()) {
    return FileResult<std::wstring>::Err(sid.error->code, sid.error->system);
  }
  auto sid_utf8 = Utf8FromUtf16(*sid.value);
  if (!sid_utf8.has_value()) {
    return FileResult<std::wstring>::Err("io");
  }
  std::string seed = *sid_utf8;
  seed.push_back(':');
  seed.append(endpoint);
  auto hash_hex = Sha256PrefixHex32(seed);
  if (!hash_hex.ok()) {
    return FileResult<std::wstring>::Err("io", hash_hex.error->system);
  }
  return FileResult<std::wstring>::Ok(L"\\\\.\\pipe\\Keeva." + *hash_hex.value);
}

FileResult<std::wstring> BuildCurrentUserPipeSddl() {
  auto sid = CurrentUserSidWide();
  if (!sid.ok()) {
    return FileResult<std::wstring>::Err(sid.error->code, sid.error->system);
  }
  return FileResult<std::wstring>::Ok(L"D:P(A;;GA;;;" + *sid.value + L")");
}

bool VerifyPeerIdentityFields(
    const std::wstring& self_exe_path,
    const std::wstring& peer_exe_path,
    LocalIpcPeerRole expected_role,
    const std::optional<std::string>& self_leaf_sha1,
    const std::optional<std::string>& peer_leaf_sha1,
    bool peer_trust_valid) {
  if (self_exe_path.empty() || peer_exe_path.empty()) {
    return false;
  }
  const auto [self_dir, self_name] = SplitParentAndName(self_exe_path);
  const auto [peer_dir, peer_name] = SplitParentAndName(peer_exe_path);
  (void)self_name;
  if (self_dir.empty() || !EqualsIgnoreCaseAscii(self_dir, peer_dir)) {
    return false;
  }
  const std::wstring_view expected_name = expected_role == LocalIpcPeerRole::kHelper
      ? std::wstring_view(L"KeevaNativeMessagingHost.exe")
      : std::wstring_view(L"Keeva.exe");
  if (!EqualsIgnoreCaseAscii(peer_name, expected_name)) {
    return false;
  }
  if (self_leaf_sha1.has_value()) {
    if (!peer_trust_valid || !peer_leaf_sha1.has_value()) {
      return false;
    }
    if (*self_leaf_sha1 != *peer_leaf_sha1) {
      return false;
    }
  }
  return true;
}

bool VerifyNamedPipePeer(HANDLE pipe, bool is_server_side, LocalIpcPeerRole expected_role) {
  if (pipe == nullptr || pipe == INVALID_HANDLE_VALUE) {
    return false;
  }
  ULONG peer_pid = 0;
  const BOOL got_pid = is_server_side
      ? ::GetNamedPipeClientProcessId(pipe, &peer_pid)
      : ::GetNamedPipeServerProcessId(pipe, &peer_pid);
  if (!got_pid || peer_pid == 0) {
    return false;
  }

  HandleGuard peer_proc{
      ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, peer_pid)};
  if (peer_proc.handle == nullptr) {
    return false;
  }

  auto self_sid = ProcessTokenUserSidBytes(::GetCurrentProcess());
  auto peer_sid = ProcessTokenUserSidBytes(peer_proc.handle);
  if (!self_sid.ok() || !peer_sid.ok()) {
    return false;
  }
  if (!::EqualSid(self_sid.value->data(), peer_sid.value->data())) {
    return false;
  }

  const auto self_exe = QueryProcessImagePath(::GetCurrentProcess());
  const auto peer_exe = QueryProcessImagePath(peer_proc.handle);
  if (!self_exe.has_value() || !peer_exe.has_value()) {
    return false;
  }

  const auto self_sha1 = ExtractEmbeddedLeafSha1Hex(*self_exe);
  std::optional<std::string> peer_sha1;
  bool peer_trust_valid = false;
  if (self_sha1.has_value()) {
    peer_sha1 = ExtractEmbeddedLeafSha1Hex(*peer_exe);
    peer_trust_valid = peer_sha1.has_value() && VerifyAuthenticodeSignature(*peer_exe);
  }
  return VerifyPeerIdentityFields(
      *self_exe, *peer_exe, expected_role, self_sha1, peer_sha1, peer_trust_valid);
}

FrameReadStatus ReadOverlappedFrame(
    HANDLE pipe, std::vector<uint8_t>* out_bytes, HANDLE stop_event) {
  if (out_bytes == nullptr || pipe == nullptr || pipe == INVALID_HANDLE_VALUE) {
    return FrameReadStatus::kIoError;
  }
  SecureWipe(*out_bytes);
  std::array<uint8_t, 4> header{};
  const FrameReadStatus header_status =
      ReadOverlappedExact(pipe, header.data(), header.size(), stop_event, true);
  if (header_status != FrameReadStatus::kOk) {
    return header_status;
  }
  const uint32_t length = static_cast<uint32_t>(header[0]) |
                          (static_cast<uint32_t>(header[1]) << 8) |
                          (static_cast<uint32_t>(header[2]) << 16) |
                          (static_cast<uint32_t>(header[3]) << 24);
  if (length > kMaxLocalIpcFrameBytes) {
    return FrameReadStatus::kProtocolError;
  }
  std::vector<uint8_t> payload(length, 0);
  if (length > 0) {
    const FrameReadStatus body_status =
        ReadOverlappedExact(pipe, payload.data(), payload.size(), stop_event, false);
    if (body_status != FrameReadStatus::kOk) {
      SecureWipe(payload);
      return body_status;
    }
  }
  *out_bytes = std::move(payload);
  return FrameReadStatus::kOk;
}

FileResult<bool> WriteOverlappedFrame(
    HANDLE pipe,
    const std::vector<uint8_t>& bytes,
    DWORD timeout_ms,
    HANDLE stop_event) {
  if (pipe == nullptr || pipe == INVALID_HANDLE_VALUE) {
    return FileResult<bool>::Err("notFound");
  }
  if (bytes.size() > kMaxLocalIpcFrameBytes) {
    return FileResult<bool>::Err("tooLarge");
  }
  std::vector<uint8_t> frame(4 + bytes.size(), 0);
  ByteBufferWiper frame_wiper{&frame};
  const uint32_t len = static_cast<uint32_t>(bytes.size());
  frame[0] = static_cast<uint8_t>(len & 0xFF);
  frame[1] = static_cast<uint8_t>((len >> 8) & 0xFF);
  frame[2] = static_cast<uint8_t>((len >> 16) & 0xFF);
  frame[3] = static_cast<uint8_t>((len >> 24) & 0xFF);
  if (!bytes.empty()) {
    std::memcpy(frame.data() + 4, bytes.data(), bytes.size());
  }
  DWORD err = ERROR_SUCCESS;
  if (!WriteOverlappedAll(pipe, frame.data(), frame.size(), timeout_ms, stop_event, &err)) {
    return FileResult<bool>::Err("io", Win32Error(err));
  }
  return FileResult<bool>::Ok(true);
}

FrameReadStatus ReadSyncFrame(HANDLE handle, std::vector<uint8_t>* out_bytes) {
  if (out_bytes == nullptr || handle == nullptr || handle == INVALID_HANDLE_VALUE) {
    return FrameReadStatus::kIoError;
  }
  SecureWipe(*out_bytes);
  std::array<uint8_t, 4> header{};
  const FrameReadStatus header_status =
      ReadSyncExact(handle, header.data(), header.size(), true);
  if (header_status != FrameReadStatus::kOk) {
    return header_status;
  }
  const uint32_t length = static_cast<uint32_t>(header[0]) |
                          (static_cast<uint32_t>(header[1]) << 8) |
                          (static_cast<uint32_t>(header[2]) << 16) |
                          (static_cast<uint32_t>(header[3]) << 24);
  if (length > kMaxLocalIpcFrameBytes) {
    return FrameReadStatus::kProtocolError;
  }
  std::vector<uint8_t> payload(length, 0);
  if (length > 0) {
    const FrameReadStatus body_status =
        ReadSyncExact(handle, payload.data(), payload.size(), false);
    if (body_status != FrameReadStatus::kOk) {
      SecureWipe(payload);
      return body_status;
    }
  }
  *out_bytes = std::move(payload);
  return FrameReadStatus::kOk;
}

FileResult<bool> WriteSyncFrame(HANDLE handle, const std::vector<uint8_t>& bytes) {
  if (handle == nullptr || handle == INVALID_HANDLE_VALUE) {
    return FileResult<bool>::Err("io");
  }
  if (bytes.size() > kMaxLocalIpcFrameBytes) {
    return FileResult<bool>::Err("tooLarge");
  }
  std::vector<uint8_t> frame(4 + bytes.size(), 0);
  ByteBufferWiper frame_wiper{&frame};
  const uint32_t len = static_cast<uint32_t>(bytes.size());
  frame[0] = static_cast<uint8_t>(len & 0xFF);
  frame[1] = static_cast<uint8_t>((len >> 8) & 0xFF);
  frame[2] = static_cast<uint8_t>((len >> 16) & 0xFF);
  frame[3] = static_cast<uint8_t>((len >> 24) & 0xFF);
  if (!bytes.empty()) {
    std::memcpy(frame.data() + 4, bytes.data(), bytes.size());
  }
  size_t offset = 0;
  while (offset < frame.size()) {
    DWORD written = 0;
    if (!::WriteFile(
            handle,
            frame.data() + offset,
            static_cast<DWORD>(frame.size() - offset),
            &written,
            nullptr) ||
        written == 0) {
      return FileResult<bool>::Err("io", Win32Error(::GetLastError()));
    }
    offset += written;
  }
  return FileResult<bool>::Ok(true);
}

}  // namespace keeva::win
