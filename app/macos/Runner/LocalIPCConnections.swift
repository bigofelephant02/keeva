import Darwin
import Foundation

extension LocalIPC {
  final class Listener {
    let source: DispatchSourceRead
    let path: String
    let lockFD: Int32
    private let cancelDone = DispatchSemaphore(value: 0)
    private let stopLock = NSLock()
    private var stopped = false

    init(path: String, acceptQueue: DispatchQueue) throws {
      self.path = path
      let dir = (path as NSString).deletingLastPathComponent
      let name = (path as NSString).lastPathComponent
      let lockPath = dir + "/." + name + ".lock"
      // All cooperating listeners hold this lock through bind, listen and unlink.
      let lock = open(lockPath, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_EXLOCK | O_NONBLOCK, 0o600)
      guard lock >= 0 else {
        let code = errno
        if code == EWOULDBLOCK { throw POSIXError(.EADDRINUSE) }
        if code == EACCES || code == EPERM { throw POSIXError(.EACCES) }
        throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
      }
      var lockInfo = stat()
      guard fstat(lock, &lockInfo) == 0,
            (lockInfo.st_mode & S_IFMT) == S_IFREG,
            lockInfo.st_uid == geteuid() else {
        Darwin.close(lock)
        throw POSIXError(.EACCES)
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
          guard info.st_uid == geteuid() else { throw POSIXError(.EACCES) }
          guard (info.st_mode & S_IFMT) == S_IFSOCK else { throw POSIXError(.EEXIST) }
          guard unlink(path) == 0 else { throw LocalIPCTransport.systemError() }
        } else if errno != ENOENT {
          throw LocalIPCTransport.systemError()
        }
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
      source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
      let done = cancelDone
      source.setCancelHandler {
        Darwin.close(fd)
        done.signal()
      }
    }

    func stop() {
      let shouldStop = stopLock.withLock {
        guard !stopped else { return false }
        stopped = true
        return true
      }
      guard shouldStop else { return }
      source.cancel()
      cancelDone.wait()
      unlink(path)
      Darwin.close(lockFD)
    }

    deinit {
      stop()
    }
  }

  final class Connection {
    private static let maxPendingEvents = 32
    let id = UUID().uuidString
    let endpoint: String
    let fd: Int32
    let generation: UUID
    let writeQueue: DispatchQueue
    private let condition = NSCondition()
    private var authenticated = false
    private var closed = false
    private var pendingEvents = 0

    init(endpoint: String, fd: Int32, generation: UUID) {
      self.endpoint = endpoint
      self.fd = fd
      self.generation = generation
      self.writeQueue = DispatchQueue(label: "tech.taicheng.keelune.ipc.write.\(id)", qos: .userInitiated)
    }

    var isAuthenticated: Bool {
      condition.lock()
      defer { condition.unlock() }
      return authenticated
    }

    var isClosed: Bool {
      condition.lock()
      defer { condition.unlock() }
      return closed
    }

    func markAuthenticated() {
      condition.lock()
      authenticated = true
      condition.unlock()
    }

    func stopIO() {
      condition.lock()
      let shouldShutdown = !closed
      if shouldShutdown {
        closed = true
        Darwin.shutdown(fd, SHUT_RDWR)
      }
      condition.broadcast()
      condition.unlock()
    }

    func acquireEventSlot() -> Bool {
      condition.lock()
      defer { condition.unlock() }
      while pendingEvents >= Self.maxPendingEvents && !closed {
        condition.wait()
      }
      guard !closed else { return false }
      pendingEvents += 1
      return true
    }

    func releaseEventSlot() {
      condition.lock()
      if pendingEvents > 0 { pendingEvents -= 1 }
      condition.broadcast()
      condition.unlock()
    }

    // Writers and the reader retain the descriptor until their last syscall returns.
    deinit { Darwin.close(fd) }
  }
}
