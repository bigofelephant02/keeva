import Foundation

/// Pure state machine coordinating creation, teardown, and recreation of the main FlutterEngine.
/// Every transition is guarded by a monotonic generation so late callbacks from a prior engine
/// cannot corrupt a newer engine instance.
struct MainEngineLifecycle: Equatable {
  enum State: Equatable {
    case headless
    case starting(generation: UInt64)
    case running(generation: UInt64)
    case draining(generation: UInt64)
  }

  enum StartDecision: Equatable {
    case start(generation: UInt64)
    case revealExisting(generation: UInt64)
    case queuedBehindTeardown(generation: UInt64)
    case ignoredTerminating
  }

  enum TeardownRequest: Equatable {
    case begin(generation: UInt64)
    case alreadyDraining(generation: UInt64)
    case alreadyHeadless
  }

  enum TeardownCompletion: Equatable {
    case idle
    case restart(generation: UInt64)
    case terminate
    case ignoredStale
  }

  private(set) var state: State = .headless
  private(set) var nextGeneration: UInt64 = 1
  private(set) var pendingActivation = false
  private(set) var pendingTermination = false

  var activeGeneration: UInt64? {
    switch state {
    case .headless:
      return nil
    case .starting(let gen), .running(let gen), .draining(let gen):
      return gen
    }
  }

  var isHeadless: Bool {
    if case .headless = state { return true }
    return false
  }

  var isDraining: Bool {
    if case .draining = state { return true }
    return false
  }

  var isRunning: Bool {
    if case .running = state { return true }
    return false
  }

  /// Registers an already-created initial engine (for example, launched from MainMenu.xib).
  mutating func adoptRunningEngine() -> UInt64 {
    if let existing = activeGeneration {
      return existing
    }
    let gen = allocateGeneration()
    state = .running(generation: gen)
    return gen
  }

  mutating func requestStart() -> StartDecision {
    if pendingTermination {
      return .ignoredTerminating
    }
    switch state {
    case .headless:
      let gen = allocateGeneration()
      state = .starting(generation: gen)
      pendingActivation = false
      return .start(generation: gen)
    case .starting(let gen), .running(let gen):
      pendingActivation = false
      return .revealExisting(generation: gen)
    case .draining(let gen):
      pendingActivation = true
      return .queuedBehindTeardown(generation: gen)
    }
  }

  mutating func markRunning(generation: UInt64) -> Bool {
    guard case .starting(let current) = state, current == generation else {
      return false
    }
    state = .running(generation: generation)
    return true
  }

  mutating func abortStart(generation: UInt64) -> TeardownCompletion {
    guard case .starting(let current) = state, current == generation else {
      return .ignoredStale
    }
    state = .headless
    if pendingTermination {
      pendingActivation = false
      return .terminate
    }
    pendingActivation = false
    return .idle
  }

  mutating func requestTeardown() -> TeardownRequest {
    switch state {
    case .headless:
      pendingActivation = false
      return .alreadyHeadless
    case .draining(let gen):
      pendingActivation = false
      return .alreadyDraining(generation: gen)
    case .starting(let gen), .running(let gen):
      pendingActivation = false
      state = .draining(generation: gen)
      return .begin(generation: gen)
    }
  }

  mutating func finishTeardown(generation: UInt64) -> TeardownCompletion {
    guard case .draining(let current) = state, current == generation else {
      return .ignoredStale
    }
    state = .headless
    if pendingTermination {
      pendingActivation = false
      return .terminate
    }
    if pendingActivation {
      pendingActivation = false
      let next = allocateGeneration()
      state = .starting(generation: next)
      return .restart(generation: next)
    }
    return .idle
  }

  /// Marks termination intent, clearing any queued activation so quitting always preempts reopen.
  mutating func requestTermination() -> Bool {
    pendingTermination = true
    pendingActivation = false
    return isHeadless
  }

  private mutating func allocateGeneration() -> UInt64 {
    let gen = nextGeneration
    nextGeneration &+= 1
    return gen
  }
}
