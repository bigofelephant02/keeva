#include "local_ipc.h"

#include <fcntl.h>
#include <poll.h>
#include <sys/eventfd.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

#include <cerrno>
#include <cstring>
#include <utility>

namespace keeva::linux_host {

namespace {

constexpr size_t kMaxLocalIpcConnections = 8;
constexpr int kSendTimeoutMs = 2000;

FileOpError MapUnixSocketError(int err) {
  switch (err) {
    case EACCES:
    case EPERM:
    case ELOOP:
      return FileOpError{"permissionDenied", PosixError(err)};
    case EADDRINUSE:
    case EEXIST:
      return FileOpError{"alreadyExists", PosixError(err)};
    case ENOENT:
      return FileOpError{"notFound", PosixError(err)};
    case ENAMETOOLONG:
    case EINVAL:
      return FileOpError{"invalidReference", PosixError(err)};
    default:
      return FileOpError{"io", PosixError(err)};
  }
}

bool DefaultVerifyHelperPeer(int fd, std::string* out_peer) {
  if (!VerifyUnixPeer(fd, LocalIpcPeerRole::kHelper)) {
    return false;
  }
  if (out_peer != nullptr) {
    *out_peer = kLocalIpcPeerHelper;
  }
  return true;
}

int CreateStopEventFd() {
  return ::eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
}

int CreateBoundListenSocket(const std::string& socket_path, int* out_errno) {
  struct sockaddr_un addr{};
  if (socket_path.size() >= sizeof(addr.sun_path)) {
    if (out_errno != nullptr) *out_errno = ENAMETOOLONG;
    return -1;
  }
  // Remove stale socket file if it exists and nothing is listening on it.
  struct stat st{};
  if (::lstat(socket_path.c_str(), &st) == 0) {
    if (!S_ISSOCK(st.st_mode)) {
      if (out_errno != nullptr) *out_errno = EACCES;
      return -1;
    }
    const int probe = ConnectUnixSocket(socket_path);
    if (probe >= 0) {
      ::close(probe);
      if (out_errno != nullptr) *out_errno = EADDRINUSE;
      return -1;
    }
    ::unlink(socket_path.c_str());
  }

  const int fd = ::socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
  if (fd < 0) {
    if (out_errno != nullptr) *out_errno = errno;
    return -1;
  }
  addr.sun_family = AF_UNIX;
  std::memcpy(addr.sun_path, socket_path.c_str(), socket_path.size() + 1);
  if (::bind(fd, reinterpret_cast<struct sockaddr*>(&addr), sizeof(addr)) != 0) {
    const int err = errno;
    ::close(fd);
    if (out_errno != nullptr) *out_errno = err;
    return -1;
  }
  if (::chmod(socket_path.c_str(), 0600) != 0 || ::listen(fd, 8) != 0) {
    const int err = errno;
    ::close(fd);
    ::unlink(socket_path.c_str());
    if (out_errno != nullptr) *out_errno = err;
    return -1;
  }
  return fd;
}

}  // namespace

LocalIpcServer::ListenerEntry::~ListenerEntry() {
  if (listen_fd >= 0) {
    ::close(listen_fd);
    listen_fd = -1;
  }
  if (stop_fd >= 0) {
    ::close(stop_fd);
    stop_fd = -1;
  }
}

LocalIpcServer::ConnectionEntry::~ConnectionEntry() {
  if (fd >= 0) {
    ::close(fd);
    fd = -1;
  }
  if (stop_fd >= 0) {
    ::close(stop_fd);
    stop_fd = -1;
  }
}

LocalIpcServer::LocalIpcServer(
    EventCallback on_event,
    SocketPathResolver resolver,
    PeerVerifier verifier)
    : on_event_(std::move(on_event)),
      resolver_(resolver ? std::move(resolver) : SocketPathResolver(ResolveSocketPath)),
      verifier_(verifier ? std::move(verifier) : PeerVerifier(DefaultVerifyHelperPeer)) {}

LocalIpcServer::~LocalIpcServer() {
  Shutdown();
}

void LocalIpcServer::SignalStop(int stop_fd) {
  if (stop_fd < 0) {
    return;
  }
  const uint64_t val = 1;
  const ssize_t ignored = ::write(stop_fd, &val, sizeof(val));
  (void)ignored;
}

void LocalIpcServer::JoinThreads(std::vector<std::thread>& threads) {
  for (auto& t : threads) {
    if (t.joinable()) {
      t.join();
    }
  }
  threads.clear();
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
    int bind_err = 0;
    const int listen_fd = CreateBoundListenSocket(*resolved.value, &bind_err);
    if (listen_fd < 0) {
      auto mapped = MapUnixSocketError(bind_err);
      return FileResult<bool>{std::nullopt, std::move(mapped)};
    }
    const int stop_fd = CreateStopEventFd();
    if (stop_fd < 0) {
      const int err = errno;
      ::close(listen_fd);
      ::unlink(resolved.value->c_str());
      return FileResult<bool>::Err("io", PosixError(err));
    }
    auto listener = std::make_shared<ListenerEntry>();
    listener->endpoint = key;
    listener->socket_path = *resolved.value;
    listener->generation = generation_;
    listener->listen_fd = listen_fd;
    listener->stop_fd = stop_fd;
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
  std::vector<std::shared_ptr<ConnectionEntry>> removed_conns;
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
    SignalStop(removed_listener->stop_fd);
    for (auto cit = connections_.begin(); cit != connections_.end();) {
      if (cit->second->endpoint == key) {
        SignalStop(cit->second->stop_fd);
        removed_conns.push_back(std::move(cit->second));
        cit = connections_.erase(cit);
      } else {
        ++cit;
      }
    }
    to_join.swap(retired_threads_);
  }
  if (removed_listener && removed_listener->thread.joinable()) {
    removed_listener->thread.join();
  }
  if (removed_listener && !removed_listener->socket_path.empty()) {
    ::unlink(removed_listener->socket_path.c_str());
  }
  for (auto& conn : removed_conns) {
    if (conn->thread.joinable()) {
      conn->thread.join();
    }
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
    auto it = connections_.find(std::string(connection_id));
    if (it == connections_.end()) {
      return FileResult<bool>::Err("notFound");
    }
    conn = it->second;
  }
  std::lock_guard<std::mutex> wlock(conn->write_mutex);
  return WriteFrame(conn->fd, bytes, kSendTimeoutMs, conn->stop_fd);
}

FileResult<bool> LocalIpcServer::Close(std::string_view connection_id) {
  std::shared_ptr<ConnectionEntry> conn;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = connections_.find(std::string(connection_id));
    if (it == connections_.end()) {
      return FileResult<bool>::Err("notFound");
    }
    conn = std::move(it->second);
    connections_.erase(it);
    SignalStop(conn->stop_fd);
  }
  if (conn && conn->thread.joinable() &&
      conn->thread.get_id() != std::this_thread::get_id()) {
    conn->thread.join();
  }
  return FileResult<bool>::Ok(true);
}

void LocalIpcServer::Shutdown() {
  std::vector<std::shared_ptr<ListenerEntry>> listeners;
  std::vector<std::shared_ptr<ConnectionEntry>> conns;
  std::vector<std::thread> retired;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (shutting_down_) {
      return;
    }
    shutting_down_ = true;
    ++generation_;
    for (auto& [_, l] : listeners_) {
      SignalStop(l->stop_fd);
      listeners.push_back(std::move(l));
    }
    listeners_.clear();
    for (auto& [_, c] : connections_) {
      SignalStop(c->stop_fd);
      conns.push_back(std::move(c));
    }
    connections_.clear();
    retired.swap(retired_threads_);
  }
  for (auto& l : listeners) {
    if (l->thread.joinable()) {
      l->thread.join();
    }
    if (!l->socket_path.empty()) {
      ::unlink(l->socket_path.c_str());
    }
  }
  for (auto& c : conns) {
    if (c->thread.joinable()) {
      c->thread.join();
    }
  }
  JoinThreads(retired);
}

void LocalIpcServer::AcceptLoop(const std::shared_ptr<ListenerEntry>& listener) {
  while (true) {
    struct pollfd fds[2];
    fds[0] = {listener->listen_fd, POLLIN, 0};
    fds[1] = {listener->stop_fd, POLLIN, 0};
    const int rc = ::poll(fds, 2, -1);
    if (rc < 0) {
      if (errno == EINTR) continue;
      break;
    }
    if ((fds[1].revents & (POLLIN | POLLHUP | POLLERR)) != 0) {
      break;
    }
    if ((fds[0].revents & POLLIN) == 0) {
      continue;
    }
    const int client_fd = ::accept4(listener->listen_fd, nullptr, nullptr, SOCK_CLOEXEC);
    if (client_fd < 0) {
      if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) {
        continue;
      }
      break;
    }
    std::string peer_name;
    if (!verifier_ || !verifier_(client_fd, &peer_name)) {
      ::close(client_fd);
      continue;
    }
    std::shared_ptr<ConnectionEntry> conn;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      if (shutting_down_ || listener->generation != generation_ ||
          connections_.size() >= kMaxLocalIpcConnections) {
        ::close(client_fd);
        continue;
      }
      const int stop_fd = CreateStopEventFd();
      if (stop_fd < 0) {
        ::close(client_fd);
        continue;
      }
      conn = std::make_shared<ConnectionEntry>();
      conn->id = "ipc-" + std::to_string(next_connection_id_++);
      conn->endpoint = listener->endpoint;
      conn->peer = std::move(peer_name);
      conn->generation = generation_;
      conn->fd = client_fd;
      conn->stop_fd = stop_fd;
      connections_.emplace(conn->id, conn);
      conn->thread = std::thread([this, conn]() { ConnectionLoop(conn); });
    }
  }
}

void LocalIpcServer::ConnectionLoop(const std::shared_ptr<ConnectionEntry>& conn) {
  if (on_event_) {
    LocalIpcEventPayload ev;
    ev.kind = LocalIpcEventKind::kConnected;
    ev.connection_id = conn->id;
    ev.peer = conn->peer;
    on_event_(std::move(ev));
  }
  while (true) {
    std::vector<uint8_t> frame;
    const auto status = ReadFrame(conn->fd, &frame, conn->stop_fd);
    if (status != FrameReadStatus::kOk) {
      SecureWipe(frame);
      break;
    }
    if (on_event_) {
      LocalIpcEventPayload ev;
      ev.kind = LocalIpcEventKind::kMessage;
      ev.connection_id = conn->id;
      ev.bytes = std::move(frame);
      on_event_(std::move(ev));
    } else {
      SecureWipe(frame);
    }
  }
  bool should_emit_disconnect = false;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = connections_.find(conn->id);
    if (it != connections_.end() && it->second.get() == conn.get()) {
      connections_.erase(it);
      retired_threads_.push_back(std::move(conn->thread));
      should_emit_disconnect = !shutting_down_ && conn->generation == generation_;
    }
  }
  if (should_emit_disconnect && on_event_) {
    LocalIpcEventPayload ev;
    ev.kind = LocalIpcEventKind::kDisconnected;
    ev.connection_id = conn->id;
    on_event_(std::move(ev));
  }
}

}  // namespace keeva::linux_host
