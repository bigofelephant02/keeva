#ifndef RUNNER_LOCAL_IPC_TRANSPORT_H_
#define RUNNER_LOCAL_IPC_TRANSPORT_H_

#include <windows.h>

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "file_store.h"

namespace keeva::win {

inline constexpr size_t kMaxLocalIpcFrameBytes = 96 * 1024;
inline constexpr char kDefaultLocalIpcEndpoint[] = "ipc.sock";
inline constexpr char kLocalIpcPeerHelper[] = "tech.taicheng.keeva.bridge";
inline constexpr wchar_t kSingleInstanceMutexName[] = L"Local\\Keeva.SingleInstance.Mutex";

enum class LocalIpcPeerRole {
  kApp,
  kHelper,
};

enum class FrameReadStatus {
  kOk,
  kEof,
  kCancelled,
  kProtocolError,
  kIoError,
};

bool IsHostLaunchCommand(const std::vector<uint8_t>& frame);
std::vector<uint8_t> EncodeHostStatusFrame(std::string_view reason);
std::optional<std::wstring> ResolveSiblingAppExecutablePath(const std::wstring& self_exe_path);
bool VerifySiblingAppExecutableForLaunch(const std::wstring& self_exe_path, const std::wstring& app_exe_path);
bool IsKeevaAppRunning(const wchar_t* mutex_name = kSingleInstanceMutexName);
std::optional<std::wstring> QueryCurrentProcessImagePath();

bool ValidateLocalIpcEndpoint(std::string_view endpoint);
FileResult<std::wstring> ResolveNamedPipePath(std::string_view endpoint);
FileResult<std::wstring> BuildCurrentUserPipeSddl();

bool VerifyPeerIdentityFields(
    const std::wstring& self_exe_path,
    const std::wstring& peer_exe_path,
    LocalIpcPeerRole expected_role,
    const std::optional<std::string>& self_leaf_sha1,
    const std::optional<std::string>& peer_leaf_sha1,
    bool peer_trust_valid);

bool VerifyNamedPipePeer(HANDLE pipe, bool is_server_side, LocalIpcPeerRole expected_role);

FrameReadStatus ReadOverlappedFrame(
    HANDLE pipe, std::vector<uint8_t>* out_bytes, HANDLE stop_event);

FileResult<bool> WriteOverlappedFrame(
    HANDLE pipe,
    const std::vector<uint8_t>& bytes,
    DWORD timeout_ms,
    HANDLE stop_event = nullptr);

FrameReadStatus ReadSyncFrame(HANDLE handle, std::vector<uint8_t>* out_bytes);
FileResult<bool> WriteSyncFrame(HANDLE handle, const std::vector<uint8_t>& bytes);

}  // namespace keeva::win

#endif  // RUNNER_LOCAL_IPC_TRANSPORT_H_
