import AppKit
import Foundation

struct SecondaryWindowVisibility: Equatable {
  let visible: Bool
  let minimized: Bool
}

struct HeldSecondaryWindows {
  private struct PromptSnapshot {
    let requestId: String
    weak var window: NSWindow?
    let state: SecondaryWindowVisibility
  }

  private struct HeldEntry {
    weak var window: NSWindow?
    let state: SecondaryWindowVisibility
  }

  private var prePrompt: [String: PromptSnapshot] = [:]
  private var entries: [String: HeldEntry] = [:]

  static func orderedIds<W: NSWindow>(open: [String: W], orderedWindows: [NSWindow]) -> [String] {
    var ordered: [String] = []
    var seen = Set<String>()
    for window in orderedWindows {
      if let match = open.first(where: { $0.value === window })?.key, seen.insert(match).inserted {
        ordered.append(match)
      }
    }
    for id in open.keys.sorted() where seen.insert(id).inserted {
      ordered.append(id)
    }
    return ordered
  }

  mutating func beginPrompt(
    requestId: String,
    id: String,
    window: NSWindow,
    activate: (NSWindow) -> Void
  ) {
    if let existing = prePrompt[id], existing.requestId == requestId, existing.window === window {
      activate(window)
      return
    }
    let snapshot = SecondaryWindowVisibility(
      visible: window.isVisible,
      minimized: window.isMiniaturized
    )
    prePrompt[id] = PromptSnapshot(requestId: requestId, window: window, state: snapshot)
    activate(window)
  }

  mutating func finishPrompt(requestId: String, id: String, approved: Bool) {
    if !approved, prePrompt[id]?.requestId == requestId {
      prePrompt.removeValue(forKey: id)
    }
  }

  mutating func hide(id: String, window: NSWindow) {
    let pending = prePrompt.removeValue(forKey: id)
    if let existing = entries[id], existing.window === window {
      window.orderOut(nil)
      return
    }
    let state: SecondaryWindowVisibility
    if let pending, pending.window === window {
      state = pending.state
    } else {
      state = SecondaryWindowVisibility(
        visible: window.isVisible,
        minimized: window.isMiniaturized
      )
    }
    entries[id] = HeldEntry(window: window, state: state)
    window.orderOut(nil)
  }

  mutating func restore(ids: [String], windowForId: (String) -> NSWindow?) {
    for id in ids {
      prePrompt.removeValue(forKey: id)
      guard let entry = entries.removeValue(forKey: id),
            let window = windowForId(id),
            entry.window === window else { continue }
      if entry.state.minimized {
        window.orderBack(nil)
        window.miniaturize(nil)
      } else if entry.state.visible {
        window.orderBack(nil)
      }
    }
  }

  mutating func remove(id: String) {
    prePrompt.removeValue(forKey: id)
    entries.removeValue(forKey: id)
  }

  mutating func removeAll() {
    prePrompt.removeAll()
    entries.removeAll()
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

/// Coordinates one-shot channel teardown and timeout settlement when closing a window or app.
struct ClosePrepareCoordinator {
  typealias TimeoutScheduler = (@escaping () -> Void) -> () -> Void

  private let scheduleTimeout: TimeoutScheduler

  init(scheduleTimeout: @escaping TimeoutScheduler = Self.defaultTimeoutScheduler) {
    self.scheduleTimeout = scheduleTimeout
  }

  static var defaultTimeoutScheduler: TimeoutScheduler {
    { timeout in
      let item = DispatchWorkItem(block: timeout)
      DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: item)
      return { item.cancel() }
    }
  }

  func prepare(
    windowOnly: Bool,
    invoke: (_ method: String, _ callback: @escaping (Bool) -> Void) -> Void,
    cleanup: @escaping (_ approved: Bool) -> Void
  ) {
    let reply = CloseReplyOnce(cleanup)
    let cancelTimeout = scheduleTimeout {
      reply.finish(false)
    }
    invoke(windowOnly ? "windowWillClose" : "applicationWillTerminate") { allowed in
      cancelTimeout()
      reply.finish(allowed)
    }
  }
}
