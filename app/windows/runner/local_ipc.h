#ifndef RUNNER_LOCAL_IPC_H_
#define RUNNER_LOCAL_IPC_H_

#include <windows.h>

#include <atomic>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <thread>
#include <unordered_map>
#include <vector>

#include "file_store.h"
#include "local_ipc_transport.h"

namespace keelune::win {

struct LocalIpcEventPayload {
  enum class Kind {
    kConnected,
    kMessage,
    kDisconnected,
  };

  Kind kind = Kind::kDisconnected;
  std::string connection_id;
  std::string peer;
  std::vector<uint8_t> bytes;
};

class LocalIpcServer {
 public:
  using EventCallback = std::function<void(LocalIpcEventPayload)>;
  using PipePathResolver = std::function<FileResult<std::wstring>(std::string_view)>;
  using PeerVerifier = std::function<bool(HANDLE pipe, std::string* out_peer)>;

  explicit LocalIpcServer(
      EventCallback on_event,
      PipePathResolver resolver = nullptr,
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
    std::wstring pipe_path;
    uint64_t generation = 0;
    HANDLE stop_event = nullptr;
    HANDLE initial_pipe = INVALID_HANDLE_VALUE;
    std::atomic<bool> stopping{false};
    std::thread thread;

    ~ListenerEntry();
  };

  struct ConnectionEntry {
    std::string id;
    std::string endpoint;
    uint64_t generation = 0;
    HANDLE pipe = INVALID_HANDLE_VALUE;
    HANDLE stop_event = nullptr;
    std::atomic<bool> authenticated{false};
    std::atomic<bool> closed{false};
    std::mutex write_mutex;
    std::thread thread;

    ~ConnectionEntry();
  };

  void AcceptLoop(const std::shared_ptr<ListenerEntry>& listener);
  void ServeConnection(const std::shared_ptr<ConnectionEntry>& conn);
  HANDLE CreateListeningPipeInstance(
      const std::wstring& pipe_path, bool first_instance, DWORD* out_error) const;
  void EmitIfSameGeneration(uint64_t generation, LocalIpcEventPayload payload);
  void JoinThreads(std::vector<std::thread>& threads);

  EventCallback on_event_;
  PipePathResolver resolver_;
  PeerVerifier verifier_;

  std::mutex mutex_;
  uint64_t generation_ = 1;
  uint64_t next_connection_id_ = 1;
  bool shutting_down_ = false;
  std::unordered_map<std::string, std::shared_ptr<ListenerEntry>> listeners_;
  std::unordered_map<std::string, std::shared_ptr<ConnectionEntry>> connections_;
  std::vector<std::thread> retired_threads_;
};

}  // namespace keelune::win

#endif  // RUNNER_LOCAL_IPC_H_
