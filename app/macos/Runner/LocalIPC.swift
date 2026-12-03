import Darwin
import Foundation

final class LocalIPC {
  enum Event {
    case connected(connectionId: String, peer: String)
    case message(connectionId: String, bytes: Data)
    case disconnected(connectionId: String)
  }

  private final class Listener {
    let source: DispatchSourceRead
    let path: String
    let lockFD: Int32

    init(path: String, queue: DispatchQueue) throws {
      self.path = path
      // All cooperating listeners hold this lock through bind, listen and unlink.
      let lock = open(path + ".lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_EXLOCK | O_NONBLOCK, 0o600)
      guard lock >= 0 else {
        if errno == EWOULDBLOCK { throw POSIXError(.EADDRINUSE) }
        throw LocalIPCTransport.systemError()
      }
      lockFD = lock
      let fd = socket(AF_UNIX, SOCK_STREAM, 0)
      var bound = false
      do {
        guard fd >= 0 else { throw LocalIPCTransport.systemError() }
        try LocalIPCTransport.configureSocket(fd)
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw LocalIPCTransport.systemError() }
        var info = stat()
        if lstat(path, &info) == 0 {
          guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid() else { throw POSIXError(.EEXIST) }
          guard unlink(path) == 0 else { throw LocalIPCTransport.systemError() }
        } else if errno != ENOENT { throw LocalIPCTransport.systemError() }
        try LocalIPCTransport.withAddress(path) { address, length in
          guard Darwin.bind(fd, address, length) == 0 else { throw LocalIPCTransport.systemError() }
        }
        bound = true
        guard chmod(path, 0o600) == 0, Darwin.listen(fd, LocalIPC.maxConnections) == 0 else {
          throw LocalIPCTransport.systemError()
        }
      } catch {
        if bound { unlink(path) }
        if fd >= 0 { Darwin.close(fd) }
        Darwin.close(lock)
        throw error
      }
      source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
      source.setCancelHandler { Darwin.close(fd) }
    }

    deinit {
      source.cancel()
      unlink(path)
      Darwin.close(lockFD)
    }
  }

  private final class Connection {
    let id = UUID().uuidString
    let fd: Int32
    let generation: UUID
    let writer = NSLock()
    // Only the state queue reads or changes these flags.
    var authenticated = false
    var closed = false

    init(_ fd: Int32, generation: UUID) {
      self.fd = fd
      self.generation = generation
    }

    func stopIO() {
      if !closed {
        closed = true
        Darwin.shutdown(fd, SHUT_RDWR)
      }
    }

    // Writers and the reader retain the descriptor until their last syscall returns.
    deinit { Darwin.close(fd) }
  }

  private static let maxConnections: Int32 = 8
  private let state = DispatchQueue(label: "tech.taicheng.keelune.ipc.state")
  private let emit: (Event) -> Void
  private var generation = UUID()
  private var listener: Listener?
  private var connections: [String: Connection] = [:]

  init(emit: @escaping (Event) -> Void) { self.emit = emit }

  func listen(endpoint: String) throws {
    try state.sync {
      let path = try LocalIPCTransport.socketPath(endpoint: endpoint)
      guard listener == nil else { throw POSIXError(.EADDRINUSE) }
      let new = try Listener(path: path, queue: state)
      new.source.setEventHandler { [weak self, weak new] in
        guard let self, let new, self.listener === new else { return }
        self.acceptConnection(from: Int32(new.source.handle))
      }
      listener = new
      new.source.resume()
    }
  }

  func stop(endpoint: String) throws {
    try state.sync {
      guard endpoint == LocalIPCTransport.endpoint else { throw POSIXError(.EINVAL) }
      guard listener != nil else { throw POSIXError(.ENOENT) }
      stopListening()
    }
  }

  func shutdown() {
    state.sync {
      generation = UUID()
      stopListening()
    }
  }

  private func stopListening() {
    listener = nil
    for connection in connections.values { connection.stopIO() }
  }

  private func acceptConnection(from listenerFD: Int32) {
    let fd = accept(listenerFD, nil, nil)
    guard fd >= 0 else { return }
    guard connections.count < Self.maxConnections else { Darwin.close(fd); return }
    let connection = Connection(fd, generation: generation)
    connections[connection.id] = connection
    DispatchQueue.global(qos: .userInitiated).async { self.serve(connection) }
  }

  private func serve(_ connection: Connection) {
    let fd = connection.fd
    var announced = false
    defer {
      state.sync { connection.stopIO() }
      if announced {
        DispatchQueue.main.sync {
          if state.sync(execute: { generation == connection.generation }) {
            emit(.disconnected(connectionId: connection.id))
          }
        }
      }
      _ = state.sync { connections.removeValue(forKey: connection.id) }
    }
    do {
      try LocalIPCTransport.configureSocket(fd)
      var timeout = timeval(tv_sec: 2, tv_usec: 0)
      guard fcntl(fd, F_SETFL, 0) == 0,
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0 else { return }
      try LocalIPCTransport.verifyPeer(of: fd, expecting: .helper)
      state.sync { connection.authenticated = true }
      announced = deliver(.connected(connectionId: connection.id, peer: LocalIPCTransport.Peer.helper.rawValue), on: connection)
      guard announced else { return }
      while let bytes = try LocalIPCTransport.readFrame(from: fd) {
        guard deliver(.message(connectionId: connection.id, bytes: bytes), on: connection) else { return }
      }
    } catch {
      // A rejected identity, truncated frame or I/O error closes this connection.
      return
    }
  }

  private func deliver(_ event: Event, on connection: Connection) -> Bool {
    // Backpressure bounds each reader to one queued frame while the main thread is busy.
    DispatchQueue.main.sync {
      guard state.sync(execute: { !connection.closed && generation == connection.generation }) else { return false }
      emit(event)
      return true
    }
  }

  func send(connectionId: String, bytes: Data) throws {
    guard bytes.count <= LocalIPCTransport.maxFrameSize else { throw POSIXError(.EMSGSIZE) }
    let connection = try state.sync { try activeConnection(connectionId) }
    connection.writer.lock()
    defer { connection.writer.unlock() }
    do {
      try LocalIPCTransport.writeFrame(bytes, to: connection.fd)
    } catch {
      // A partial write cannot be retried on the same stream.
      state.sync { connection.stopIO() }
      throw error
    }
  }

  func close(connectionId: String) throws {
    try state.sync { try activeConnection(connectionId).stopIO() }
  }

  private func activeConnection(_ id: String) throws -> Connection {
    guard let connection = connections[id], connection.authenticated, !connection.closed else {
      throw POSIXError(.ENOTCONN)
    }
    return connection
  }
}
