import Darwin
import Foundation

final class LocalIPC {
  enum Event {
    case connected(connectionId: String, peer: String)
    case message(connectionId: String, bytes: Data)
    case disconnected(connectionId: String)
  }

  static let maxConnections: Int32 = 8
  private let state = DispatchQueue(label: "tech.taicheng.keelune.ipc.state")
  private let acceptQueue = DispatchQueue(label: "tech.taicheng.keelune.ipc.accept", qos: .userInitiated)
  private let emitQueue: DispatchQueue
  private let resolveSocketPath: (String) throws -> String
  private let verifyPeer: (Int32) throws -> Void
  private let emit: (Event) -> Void
  private var generation = UUID()
  private var listeners: [String: Listener] = [:]
  private var connections: [String: Connection] = [:]

  init(
    resolveSocketPath: @escaping (String) throws -> String = { try LocalIPCTransport.socketPath(endpoint: $0) },
    verifyPeer: @escaping (Int32) throws -> Void = { try LocalIPCTransport.verifyPeer(of: $0, expecting: .helper) },
    emitQueue: DispatchQueue = DispatchQueue(label: "tech.taicheng.keelune.ipc.events", qos: .userInitiated),
    emit: @escaping (Event) -> Void
  ) {
    self.resolveSocketPath = resolveSocketPath
    self.verifyPeer = verifyPeer
    self.emitQueue = emitQueue
    self.emit = emit
  }

  func listen(endpoint: String) throws {
    try LocalIPCTransport.validateEndpoint(endpoint)
    let path = try resolveSocketPath(endpoint)
    try state.sync {
      guard listeners[endpoint] == nil else { throw POSIXError(.EADDRINUSE) }
      let new = try Listener(path: path, acceptQueue: acceptQueue)
      new.source.setEventHandler { [weak self, weak new] in
        guard let self, let new else { return }
        let fd = accept(Int32(new.source.handle), nil, nil)
        guard fd >= 0 else { return }
        self.state.async {
          guard self.listeners[endpoint] === new, self.connections.count < Self.maxConnections else {
            Darwin.close(fd)
            return
          }
          let connection = Connection(endpoint: endpoint, fd: fd, generation: self.generation)
          self.connections[connection.id] = connection
          DispatchQueue.global(qos: .userInitiated).async { self.serve(connection) }
        }
      }
      listeners[endpoint] = new
      new.source.resume()
    }
  }

  func stop(endpoint: String) throws {
    try LocalIPCTransport.validateEndpoint(endpoint)
    let removed: Listener = try state.sync {
      guard let listener = listeners.removeValue(forKey: endpoint) else {
        throw POSIXError(.ENOENT)
      }
      for connection in connections.values where connection.endpoint == endpoint {
        connection.stopIO()
      }
      return listener
    }
    removed.stop()
  }

  func shutdown() {
    let removedListeners: [Listener] = state.sync {
      generation = UUID()
      let all = Array(listeners.values)
      listeners.removeAll()
      for connection in connections.values { connection.stopIO() }
      return all
    }
    for listener in removedListeners {
      listener.stop()
    }
  }

  private func serve(_ connection: Connection) {
    let fd = connection.fd
    var announced = false
    defer {
      connection.stopIO()
      _ = state.sync { connections.removeValue(forKey: connection.id) }
      if announced {
        emitQueue.async { [weak self] in
          guard let self else { return }
          let sameGeneration = self.state.sync { self.generation == connection.generation }
          if sameGeneration {
            self.emit(.disconnected(connectionId: connection.id))
          }
        }
      }
    }
    do {
      try LocalIPCTransport.configureSocket(fd)
      var timeout = timeval(tv_sec: 2, tv_usec: 0)
      guard fcntl(fd, F_SETFL, 0) == 0,
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0 else { return }
      try verifyPeer(fd)
      connection.markAuthenticated()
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
    guard connection.acquireEventSlot() else { return false }
    let canEmit = state.sync { !connection.isClosed && generation == connection.generation }
    guard canEmit else {
      connection.releaseEventSlot()
      return false
    }
    emitQueue.async { [weak self] in
      defer { connection.releaseEventSlot() }
      guard let self else { return }
      let active = self.state.sync { !connection.isClosed && self.generation == connection.generation }
      guard active else { return }
      self.emit(event)
    }
    return true
  }

  func send(connectionId: String, bytes: Data, completion: @escaping (Result<Void, Error>) -> Void) {
    guard bytes.count <= LocalIPCTransport.maxFrameSize else {
      completion(.failure(POSIXError(.EMSGSIZE)))
      return
    }
    let connection: Connection
    do {
      connection = try state.sync { try activeConnection(connectionId) }
    } catch {
      completion(.failure(error))
      return
    }
    connection.writeQueue.async { [weak self] in
      guard !connection.isClosed else {
        completion(.failure(POSIXError(.ENOTCONN)))
        return
      }
      do {
        try LocalIPCTransport.writeFrame(bytes, to: connection.fd)
        completion(.success(()))
      } catch {
        // A partial write cannot be retried on the same stream.
        connection.stopIO()
        self?.state.async {
          _ = self?.connections.removeValue(forKey: connection.id)
        }
        completion(.failure(error))
      }
    }
  }

  func close(connectionId: String) throws {
    let connection = try state.sync { try activeConnection(connectionId) }
    connection.stopIO()
  }

  private func activeConnection(_ id: String) throws -> Connection {
    guard let connection = connections[id], connection.isAuthenticated, !connection.isClosed else {
      throw POSIXError(.ENOTCONN)
    }
    return connection
  }
}
