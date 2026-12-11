import Foundation

/// Process-wide IPC coordinator whose listener lifetime is independent of EventChannel subscribers.
final class LocalIPCController {
  static let shared = LocalIPCController()

  private let controlQueue = DispatchQueue(label: "tech.taicheng.keelune.local-ipc.control", qos: .userInitiated)
  private let sinkLock = NSLock()
  private var sinkToken: UUID?
  private var emitSink: (([String: Any]) -> Void)?
  private lazy var service: LocalIPC = LocalIPC { [weak self] event in
    self?.forward(event)
  }

  init(makeService: ((@escaping (LocalIPC.Event) -> Void) -> LocalIPC)? = nil) {
    if let makeService {
      self.service = makeService { [weak self] event in
        self?.forward(event)
      }
    }
  }

  @discardableResult
  func attachEventSink(_ sink: @escaping ([String: Any]) -> Void) -> UUID {
    let token = UUID()
    sinkLock.withLock {
      sinkToken = token
      emitSink = sink
    }
    return token
  }

  func detachEventSink(_ token: UUID? = nil) {
    sinkLock.withLock {
      if let token, sinkToken != token { return }
      sinkToken = nil
      emitSink = nil
    }
  }

  func shutdown() {
    detachEventSink()
    controlQueue.async { [service] in
      service.shutdown()
    }
  }

  func listen(endpoint: String, reply: @escaping PlatformReply) {
    runControl(reply) { [service] in
      try service.listen(endpoint: endpoint)
    }
  }

  func stop(endpoint: String, reply: @escaping PlatformReply) {
    runControl(reply) { [service] in
      try service.stop(endpoint: endpoint)
    }
  }

  func send(connectionId: String, bytes: Data, reply: @escaping PlatformReply) {
    service.send(connectionId: connectionId, bytes: bytes) { result in
      let mapped: Result<Any?, PlatformChannelError> = result.map { _ in nil }.mapError { error in
        let failure = FileOperationError(error)
        return PlatformChannelError(code: failure.rawValue, systemError: failure.systemError)
      }
      DispatchQueue.main.async { reply(mapped) }
    }
  }

  func close(connectionId: String, reply: @escaping PlatformReply) {
    runControl(reply) { [service] in
      try service.close(connectionId: connectionId)
    }
  }

  private func runControl(_ reply: @escaping PlatformReply, _ work: @escaping () throws -> Void) {
    controlQueue.async {
      let outcome: Result<Any?, PlatformChannelError>
      do {
        try work()
        outcome = .success(nil)
      } catch {
        let failure = FileOperationError(error)
        outcome = .failure(PlatformChannelError(code: failure.rawValue, systemError: failure.systemError))
      }
      DispatchQueue.main.async { reply(outcome) }
    }
  }

  private func forward(_ event: LocalIPC.Event) {
    let payload: [String: Any]
    switch event {
    case let .connected(id, peer):
      payload = ["event": "localIpcConnected", "connectionId": id, "peer": peer]
    case let .message(id, bytes):
      payload = ["event": "localIpcMessage", "connectionId": id, "bytes": PlatformBytes(bytes)]
    case let .disconnected(id):
      payload = ["event": "localIpcDisconnected", "connectionId": id]
    }
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      let sink = self.sinkLock.withLock { self.emitSink }
      sink?(payload)
    }
  }
}

final class LocalIPCChannelHandler: PlatformMethodHandling {
  private let controller: LocalIPCController

  init(controller: LocalIPCController = .shared) {
    self.controller = controller
  }

  func handle(method: String, arguments: Any?, reply: @escaping PlatformReply) -> Bool {
    let args = arguments as? [String: Any] ?? [:]
    switch method {
    case "localIpcListen":
      guard let endpoint = args["endpoint"] as? String else {
        reply(.failure(.io))
        return true
      }
      controller.listen(endpoint: endpoint, reply: reply)
    case "localIpcStop":
      guard let endpoint = args["endpoint"] as? String else {
        reply(.failure(.io))
        return true
      }
      controller.stop(endpoint: endpoint, reply: reply)
    case "localIpcSend":
      guard let id = args["connectionId"] as? String,
            let bytes = PlatformChannelArguments.bytes(args["bytes"]) else {
        reply(.failure(.io))
        return true
      }
      controller.send(connectionId: id, bytes: bytes, reply: reply)
    case "localIpcClose":
      guard let id = args["connectionId"] as? String else {
        reply(.failure(.io))
        return true
      }
      controller.close(connectionId: id, reply: reply)
    default:
      return false
    }
    return true
  }
}
