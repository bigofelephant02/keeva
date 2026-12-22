#ifndef RUNNER_LOCAL_IPC_H_
#define RUNNER_LOCAL_IPC_H_

#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <thread>
#include <unordered_map>
#include <vector>

#include "local_ipc_transport.h"

namespace keeva::linux_host {

enum class LocalIpcEventKind {
  kConnected,
  kMessage,
  kDisconnected,
};

struct LocalIpcEventPayload {
  LocalIpcEventKind kind = LocalIpcEventKind::kDisconnected;
  std::string connection_id;
  std::string peer;
  std::vector<uint8_t> bytes;
};

class LocalIpcServer {
 public:
  using EventCallback = std::function<void(LocalIpcEventPayload)>;
  using SocketPathResolver = std::function<FileResult<std::string>(std::string_view endpoint)>;
  using PeerVerifier = std::function<bool(int fd, std::string* out_peer)>;

  explicit LocalIpcServer(
      EventCallback on_event,
      SocketPathResolver resolver = nullptr,
      PeerVerifier verifier = nullptr);
  ~LocalIpcServer();

  LocalIpcServer(const LocalIpcServer&) = delete;
  LocalIpcServer& operator=(const LocalIpcServer&) = delete;

  FileResult<bool> Listen(std::string_view endpoint);
  FileResult<bool> Stop(std::string_view endpoint);
  FileResult<bool> Send(std::string_view connection_id, const std::vector<uint8_t>& bytes);
  FileResult<bool> Close(std::string_view connection_id);
  void Shutdown();

 private:
  struct ListenerEntry {
    std::string endpoint;
    std::string socket_path;
    uint64_t generation = 0;
    int listen_fd = -1;
    int stop_fd = -1;
    std::thread thread;
    ~ListenerEntry();
  };

  struct ConnectionEntry {
    std::string id;
    std::string endpoint;
    std::string peer;
    uint64_t generation = 0;
    int fd = -1;
    int stop_fd = -1;
    std::mutex write_mutex;
    std::thread thread;
    ~ConnectionEntry();
  };

  void AcceptLoop(const std::shared_ptr<ListenerEntry>& listener);
  void ConnectionLoop(const std::shared_ptr<ConnectionEntry>& conn);
  static void SignalStop(int stop_fd);
  static void JoinThreads(std::vector<std::thread>& threads);

  EventCallback on_event_;
  SocketPathResolver resolver_;
  PeerVerifier verifier_;

  std::mutex mutex_;
  uint64_t generation_ = 1;
  uint64_t next_connection_id_ = 1;
  bool shutting_down_ = false;
  std::unordered_map<std::string, std::shared_ptr<ListenerEntry>> listeners_;
  std::unordered_map<std::string, std::shared_ptr<ConnectionEntry>> connections_;
  std::vector<std::thread> retired_threads_;
};

}  // namespace keeva::linux_host

#endif  // RUNNER_LOCAL_IPC_H_
