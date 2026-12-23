#ifndef RUNNER_LOCAL_IPC_TRANSPORT_H_
#define RUNNER_LOCAL_IPC_TRANSPORT_H_

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "utils.h"

namespace keeva::linux_host {

inline constexpr size_t kMaxLocalIpcFrameBytes = 96 * 1024;
inline constexpr char kDefaultLocalIpcEndpoint[] = "ipc.sock";
inline constexpr char kLocalIpcPeerHelper[] = "tech.taicheng.keeva.bridge";
inline constexpr char kAppBinaryName[] = "keeva";
inline constexpr char kHelperBinaryName[] = "KeevaNativeMessagingHost";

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

bool ValidateLocalIpcEndpoint(std::string_view endpoint);
FileResult<std::string> ResolveSocketDirectory();
FileResult<std::string> ResolveSocketPath(std::string_view endpoint);
FileResult<std::string> ResolveSocketPathInDir(std::string_view dir, std::string_view endpoint);

std::optional<std::string> ResolveSiblingExecutablePath(
    std::string_view self_exe_path, std::string_view target_binary_name);

bool VerifyPeerIdentityFields(
    std::string_view self_exe_path,
    std::string_view peer_exe_path,
    LocalIpcPeerRole expected_role,
    uint32_t self_uid,
    uint32_t peer_uid);

bool VerifyUnixPeer(int fd, LocalIpcPeerRole expected_role);

int ConnectUnixSocket(const std::string& socket_path);
int ConnectVerifiedUnixSocket(const std::string& socket_path, LocalIpcPeerRole expected_role);

FrameReadStatus ReadFrame(int fd, std::vector<uint8_t>* out_bytes, int stop_fd = -1);
FileResult<bool> WriteFrame(
    int fd,
    const std::vector<uint8_t>& bytes,
    int timeout_ms = 2000,
    int stop_fd = -1);

FrameReadStatus ReadSyncFrame(int fd, std::vector<uint8_t>* out_bytes);
FileResult<bool> WriteSyncFrame(int fd, const std::vector<uint8_t>& bytes);

}  // namespace keeva::linux_host

#endif  // RUNNER_LOCAL_IPC_TRANSPORT_H_
