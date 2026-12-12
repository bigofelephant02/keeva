#include "local_ipc.h"

#include <sddl.h>

#include <utility>

#include "utils.h"

namespace keelune::win {

namespace {

constexpr size_t kMaxLocalIpcConnections = 8;
constexpr DWORD kPipeBufferBytes = 64 * 1024;
constexpr DWORD kSendTimeoutMs = 2000;

struct LocalFreeGuard {
  void* ptr = nullptr;
  ~LocalFreeGuard() {
    if (ptr != nullptr) {
      ::LocalFree(ptr);
    }
  }
};

struct HandleGuard {
  HANDLE handle = nullptr;
  ~HandleGuard() {
    if (handle != nullptr && handle != INVALID_HANDLE_VALUE) {
      ::CloseHandle(handle);
    }
  }
};

FileOpError MapWin32PipeError(DWORD err) {
  switch (err) {
    case ERROR_ACCESS_DENIED:
      return FileOpError{"permissionDenied", Win32Error(err)};
    case ERROR_ALREADY_EXISTS:
    case ERROR_PIPE_BUSY:
      return FileOpError{"alreadyExists", Win32Error(err)};
    case ERROR_FILE_NOT_FOUND:
    case ERROR_PATH_NOT_FOUND:
      return FileOpError{"notFound", Win32Error(err)};
    default:
      return FileOpError{"io", Win32Error(err)};
  }
}

bool DefaultVerifyHelperPeer(HANDLE pipe, std::string* out_peer) {
  if (!VerifyNamedPipePeer(pipe, true, LocalIpcPeerRole::kHelper)) {
    return false;
  }
  if (out_peer != nullptr) {
    *out_peer = kLocalIpcPeerHelper;
  }
  return true;
}

}  // namespace

LocalIpcServer::ListenerEntry::~ListenerEntry() {
  if (initial_pipe != INVALID_HANDLE_VALUE && initial_pipe != nullptr) {
    ::CloseHandle(initial_pipe);
    initial_pipe = INVALID_HANDLE_VALUE;
  }
  if (stop_event != nullptr) {
    ::CloseHandle(stop_event);
    stop_event = nullptr;
  }
}

LocalIpcServer::ConnectionEntry::~ConnectionEntry() {
  if (pipe != INVALID_HANDLE_VALUE && pipe != nullptr) {
    ::CloseHandle(pipe);
    pipe = INVALID_HANDLE_VALUE;
  }
  if (stop_event != nullptr) {
    ::CloseHandle(stop_event);
    stop_event = nullptr;
  }
}

LocalIpcServer::LocalIpcServer(
    EventCallback on_event,
    PipePathResolver resolver,
    PeerVerifier verifier)
    : on_event_(std::move(on_event)),
      resolver_(resolver ? std::move(resolver) : PipePathResolver(ResolveNamedPipePath)),
      verifier_(verifier ? std::move(verifier) : PeerVerifier(DefaultVerifyHelperPeer)) {}

LocalIpcServer::~LocalIpcServer() {
  Shutdown();
}

HANDLE LocalIpcServer::CreateListeningPipeInstance(
    const std::wstring& pipe_path, bool first_instance, DWORD* out_error) const {
  auto sddl = BuildCurrentUserPipeSddl();
  if (!sddl.ok()) {
    if (out_error != nullptr) {
      *out_error = ERROR_ACCESS_DENIED;
    }
    return INVALID_HANDLE_VALUE;
  }
  PSECURITY_DESCRIPTOR sd = nullptr;
  if (!::ConvertStringSecurityDescriptorToSecurityDescriptorW(
          sddl.value->c_str(), SDDL_REVISION_1, &sd, nullptr) ||
      sd == nullptr) {
    if (out_error != nullptr) {
      *out_error = ::GetLastError();
    }
    return INVALID_HANDLE_VALUE;
  }
  LocalFreeGuard sd_guard{sd};

  SECURITY_ATTRIBUTES sa{};
  sa.nLength = sizeof(sa);
  sa.lpSecurityDescriptor = sd;
  sa.bInheritHandle = FALSE;

  DWORD open_mode = PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED;
  if (first_instance) {
    open_mode |= FILE_FLAG_FIRST_PIPE_INSTANCE;
  }
  const DWORD pipe_mode =
      PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS;
  HANDLE pipe = ::CreateNamedPipeW(
      pipe_path.c_str(),
      open_mode,
      pipe_mode,
      PIPE_UNLIMITED_INSTANCES,
      kPipeBufferBytes,
      kPipeBufferBytes,
      0,
      &sa);
  if (pipe == INVALID_HANDLE_VALUE && out_error != nullptr) {
    *out_error = ::GetLastError();
  }
  return pipe;
}

FileResult<bool> LocalIpcServer::Listen(std::string_view endpoint) {
  if (!ValidateLocalIpcEndpoint(endpoint)) {
    return FileResult<bool>::Err("invalidReference");
  }
  auto resolved = resolver_(endpoint);
  if (!resolved.ok()) {
    return FileResult<bool>::Err(resolved.error->code, resolved.error->system);
  }

  std::vector<std::thread> to_join;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (shutting_down_) {
      return FileResult<bool>::Err("io");
    }
    to_join.swap(retired_threads_);
    const std::string key(endpoint);
    if (listeners_.count(key) != 0) {
      JoinThreads(to_join);
      return FileResult<bool>::Err("alreadyExists");
    }

    DWORD pipe_err = ERROR_SUCCESS;
    HANDLE initial_pipe = CreateListeningPipeInstance(*resolved.value, true, &pipe_err);
    if (initial_pipe == INVALID_HANDLE_VALUE) {
      auto mapped = MapWin32PipeError(pipe_err);
      return FileResult<bool>{std::nullopt, std::move(mapped)};
    }
    HANDLE stop_event = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (stop_event == nullptr) {
      const DWORD err = ::GetLastError();
      ::CloseHandle(initial_pipe);
      return FileResult<bool>::Err("io", Win32Error(err));
    }

    auto listener = std::make_shared<ListenerEntry>();
    listener->endpoint = key;
    listener->pipe_path = *resolved.value;
    listener->generation = generation_;
    listener->stop_event = stop_event;
    listener->initial_pipe = initial_pipe;
    listeners_.emplace(key, listener);
    listener->thread = std::thread([this, listener]() { AcceptLoop(listener); });
  }
  JoinThreads(to_join);
  return FileResult<bool>::Ok(true);
}

FileResult<bool> LocalIpcServer::Stop(std::string_view endpoint) {
  if (!ValidateLocalIpcEndpoint(endpoint)) {
    return FileResult<bool>::Err("invalidReference");
  }
  std::shared_ptr<ListenerEntry> removed_listener;
  std::vector<std::thread> to_join;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    const std::string key(endpoint);
    auto it = listeners_.find(key);
    if (it == listeners_.end()) {
      return FileResult<bool>::Err("notFound");
    }
    removed_listener = std::move(it->second);
    listeners_.erase(it);
    if (removed_listener) {
      removed_listener->stopping = true;
      if (removed_listener->stop_event != nullptr) {
        ::SetEvent(removed_listener->stop_event);
      }
      if (removed_listener->thread.joinable()) {
        to_join.push_back(std::move(removed_listener->thread));
      }
    }
    for (const auto& [_, conn] : connections_) {
      if (conn && conn->endpoint == key) {
        conn->closed = true;
        if (conn->stop_event != nullptr) {
          ::SetEvent(conn->stop_event);
        }
        if (conn->pipe != INVALID_HANDLE_VALUE && conn->pipe != nullptr) {
          ::CancelIoEx(conn->pipe, nullptr);
        }
        if (conn->thread.joinable()) {
          to_join.push_back(std::move(conn->thread));
        }
      }
    }
    for (auto& t : retired_threads_) {
      to_join.push_back(std::move(t));
    }
    retired_threads_.clear();
  }
  JoinThreads(to_join);
  return FileResult<bool>::Ok(true);
}

FileResult<bool> LocalIpcServer::Send(
    std::string_view connection_id, const std::vector<uint8_t>& bytes) {
  if (bytes.size() > kMaxLocalIpcFrameBytes) {
    return FileResult<bool>::Err("tooLarge");
  }
  std::shared_ptr<ConnectionEntry> conn;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (shutting_down_) {
      return FileResult<bool>::Err("notFound");
    }
    auto it = connections_.find(std::string(connection_id));
    if (it == connections_.end() || !it->second ||
        !it->second->authenticated.load() || it->second->closed.load()) {
      return FileResult<bool>::Err("notFound");
    }
    conn = it->second;
  }

  std::lock_guard<std::mutex> write_lock(conn->write_mutex);
  if (conn->closed.load() || conn->pipe == INVALID_HANDLE_VALUE) {
    return FileResult<bool>::Err("notFound");
  }
  auto res = WriteOverlappedFrame(conn->pipe, bytes, kSendTimeoutMs, conn->stop_event);
  if (!res.ok()) {
    conn->closed = true;
    if (conn->stop_event != nullptr) {
      ::SetEvent(conn->stop_event);
    }
    ::CancelIoEx(conn->pipe, nullptr);
  }
  return res;
}

FileResult<bool> LocalIpcServer::Close(std::string_view connection_id) {
  std::shared_ptr<ConnectionEntry> conn;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = connections_.find(std::string(connection_id));
    if (it == connections_.end() || !it->second ||
        !it->second->authenticated.load() || it->second->closed.load()) {
      return FileResult<bool>::Err("notFound");
    }
    conn = it->second;
    conn->closed = true;
  }
  if (conn->stop_event != nullptr) {
    ::SetEvent(conn->stop_event);
  }
  if (conn->pipe != INVALID_HANDLE_VALUE && conn->pipe != nullptr) {
    ::CancelIoEx(conn->pipe, nullptr);
  }
  return FileResult<bool>::Ok(true);
}

void LocalIpcServer::Shutdown() {
  std::vector<std::shared_ptr<ListenerEntry>> listeners;
  std::vector<std::thread> to_join;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (shutting_down_) {
      return;
    }
    shutting_down_ = true;
    ++generation_;

    for (auto& [_, listener] : listeners_) {
      if (listener) {
        listener->stopping = true;
        if (listener->stop_event != nullptr) {
          ::SetEvent(listener->stop_event);
        }
        if (listener->thread.joinable()) {
          to_join.push_back(std::move(listener->thread));
        }
        listeners.push_back(std::move(listener));
      }
    }
    listeners_.clear();

    for (auto& [_, conn] : connections_) {
      if (conn) {
        conn->closed = true;
        if (conn->stop_event != nullptr) {
          ::SetEvent(conn->stop_event);
        }
        if (conn->pipe != INVALID_HANDLE_VALUE && conn->pipe != nullptr) {
          ::CancelIoEx(conn->pipe, nullptr);
        }
        if (conn->thread.joinable()) {
          to_join.push_back(std::move(conn->thread));
        }
      }
    }
    for (auto& t : retired_threads_) {
      to_join.push_back(std::move(t));
    }
    retired_threads_.clear();
  }
  JoinThreads(to_join);
}

void LocalIpcServer::AcceptLoop(const std::shared_ptr<ListenerEntry>& listener) {
  HANDLE current_pipe = listener->initial_pipe;
  listener->initial_pipe = INVALID_HANDLE_VALUE;

  while (!listener->stopping.load()) {
    if (current_pipe == INVALID_HANDLE_VALUE) {
      DWORD err = ERROR_SUCCESS;
      current_pipe = CreateListeningPipeInstance(listener->pipe_path, false, &err);
      if (current_pipe == INVALID_HANDLE_VALUE) {
        break;
      }
    }

    HandleGuard connect_event{::CreateEventW(nullptr, TRUE, FALSE, nullptr)};
    if (connect_event.handle == nullptr) {
      ::CloseHandle(current_pipe);
      break;
    }

    OVERLAPPED ov{};
    ov.hEvent = connect_event.handle;
    const BOOL connected_now = ::ConnectNamedPipe(current_pipe, &ov);
    bool client_ready = false;
    if (connected_now) {
      client_ready = true;
    } else {
      const DWORD err = ::GetLastError();
      if (err == ERROR_PIPE_CONNECTED) {
        client_ready = true;
      } else if (err == ERROR_IO_PENDING) {
        HANDLE handles[2] = {connect_event.handle, listener->stop_event};
        const DWORD wait_res = ::WaitForMultipleObjects(2, handles, FALSE, INFINITE);
        if (wait_res == WAIT_OBJECT_0) {
          DWORD unused = 0;
          client_ready = ::GetOverlappedResult(current_pipe, &ov, &unused, TRUE) != FALSE;
        } else {
          ::CancelIoEx(current_pipe, &ov);
          DWORD unused = 0;
          ::GetOverlappedResult(current_pipe, &ov, &unused, TRUE);
          ::CloseHandle(current_pipe);
          current_pipe = INVALID_HANDLE_VALUE;
          break;
        }
      }
    }

    if (!client_ready || listener->stopping.load()) {
      ::CloseHandle(current_pipe);
      current_pipe = INVALID_HANDLE_VALUE;
      continue;
    }

    HANDLE accepted_pipe = current_pipe;
    current_pipe = INVALID_HANDLE_VALUE;

    HANDLE conn_stop = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (conn_stop == nullptr) {
      ::DisconnectNamedPipe(accepted_pipe);
      ::CloseHandle(accepted_pipe);
      continue;
    }

    std::shared_ptr<ConnectionEntry> conn;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      if (shutting_down_ || listener->stopping.load() ||
          connections_.size() >= kMaxLocalIpcConnections) {
        ::CloseHandle(conn_stop);
        ::DisconnectNamedPipe(accepted_pipe);
        ::CloseHandle(accepted_pipe);
        continue;
      }
      conn = std::make_shared<ConnectionEntry>();
      conn->id = "win-ipc-" + std::to_string(next_connection_id_++);
      conn->endpoint = listener->endpoint;
      conn->generation = listener->generation;
      conn->pipe = accepted_pipe;
      conn->stop_event = conn_stop;
      connections_.emplace(conn->id, conn);
      conn->thread = std::thread([this, conn]() { ServeConnection(conn); });
    }
  }

  if (current_pipe != INVALID_HANDLE_VALUE) {
    ::CloseHandle(current_pipe);
  }
}

void LocalIpcServer::ServeConnection(const std::shared_ptr<ConnectionEntry>& conn) {
  bool announced = false;
  std::string peer;
  if (!conn->closed.load() && verifier_ && verifier_(conn->pipe, &peer)) {
    conn->authenticated = true;
    announced = true;
    EmitIfSameGeneration(
        conn->generation,
        LocalIpcEventPayload{
            LocalIpcEventPayload::Kind::kConnected,
            conn->id,
            peer,
            {},
        });

    std::vector<uint8_t> frame;
    while (!conn->closed.load()) {
      const FrameReadStatus status = ReadOverlappedFrame(conn->pipe, &frame, conn->stop_event);
      if (status != FrameReadStatus::kOk) {
        SecureWipe(frame);
        break;
      }
      EmitIfSameGeneration(
          conn->generation,
          LocalIpcEventPayload{
              LocalIpcEventPayload::Kind::kMessage,
              conn->id,
              {},
              std::move(frame),
          });
      SecureWipe(frame);
    }
  }

  {
    std::lock_guard<std::mutex> write_lock(conn->write_mutex);
    conn->closed = true;
    if (conn->pipe != INVALID_HANDLE_VALUE && conn->pipe != nullptr) {
      ::DisconnectNamedPipe(conn->pipe);
      ::CloseHandle(conn->pipe);
      conn->pipe = INVALID_HANDLE_VALUE;
    }
  }

  {
    std::lock_guard<std::mutex> lock(mutex_);
    connections_.erase(conn->id);
    if (conn->thread.joinable()) {
      retired_threads_.push_back(std::move(conn->thread));
    }
  }

  if (announced) {
    EmitIfSameGeneration(
        conn->generation,
        LocalIpcEventPayload{
            LocalIpcEventPayload::Kind::kDisconnected,
            conn->id,
            {},
            {},
        });
  }
}

void LocalIpcServer::EmitIfSameGeneration(uint64_t generation, LocalIpcEventPayload payload) {
  bool same_gen = false;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    same_gen = (generation_ == generation);
  }
  if (same_gen && on_event_) {
    on_event_(std::move(payload));
  } else {
    SecureWipe(payload.bytes);
  }
}

void LocalIpcServer::JoinThreads(std::vector<std::thread>& threads) {
  for (auto& t : threads) {
    if (t.joinable()) {
      t.join();
    }
  }
  threads.clear();
}

}  // namespace keelune::win
