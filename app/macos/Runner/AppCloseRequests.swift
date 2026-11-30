import Foundation

struct AppCloseRequests {
  private var active: UUID?
  private var terminationPending = false

  mutating func begin() -> UUID? {
    guard active == nil else { return nil }
    let request = UUID()
    active = request
    return request
  }

  mutating func requestTermination() -> Bool {
    guard active != nil else { return true }
    terminationPending = true
    return false
  }

  mutating func finish(_ request: UUID) -> Bool? {
    guard active == request else { return nil }
    active = nil
    let shouldTerminate = terminationPending
    terminationPending = false
    return shouldTerminate
  }
}

/// Used on the main queue for the result and timeout of the same native request.
final class CloseReplyOnce {
  private var completion: ((Bool) -> Void)?

  init(_ completion: @escaping (Bool) -> Void) {
    self.completion = completion
  }

  func finish(_ allowed: Bool, beforeReply: () -> Void = {}) {
    guard let completion else { return }
    self.completion = nil
    beforeReply()
    completion(allowed)
  }
}
