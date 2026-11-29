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
