import XCTest

final class MainEngineLifecycleTests: XCTestCase {
  func testTwentyFiveHideAndRecreateCyclesAdvanceGenerationMonotonically() {
    var lifecycle = MainEngineLifecycle()
    var seen = Set<UInt64>()
    let initial = lifecycle.adoptRunningEngine()
    XCTAssertTrue(seen.insert(initial).inserted)

    for _ in 0..<25 {
      guard case .begin(let closingGen) = lifecycle.requestTeardown() else {
        return XCTFail("expected teardown to begin")
      }
      XCTAssertEqual(lifecycle.state, .draining(generation: closingGen))
      XCTAssertEqual(lifecycle.finishTeardown(generation: closingGen), .idle)
      XCTAssertTrue(lifecycle.isHeadless)

      guard case .start(let nextGen) = lifecycle.requestStart() else {
        return XCTFail("expected start from headless")
      }
      XCTAssertTrue(seen.insert(nextGen).inserted)
      XCTAssertGreaterThan(nextGen, closingGen)
      XCTAssertTrue(lifecycle.markRunning(generation: nextGen))
      XCTAssertTrue(lifecycle.isRunning)
    }
    XCTAssertEqual(seen.count, 26)
  }

  func testOverlappingHideShowHideQueuesAndCancelsCleanly() {
    var lifecycle = MainEngineLifecycle()
    let gen1 = lifecycle.adoptRunningEngine()

    XCTAssertEqual(lifecycle.requestTeardown(), .begin(generation: gen1))
    XCTAssertEqual(lifecycle.requestStart(), .queuedBehindTeardown(generation: gen1))
    XCTAssertTrue(lifecycle.pendingActivation)

    // Second hide while draining cancels the queued activation instead of starting another engine.
    XCTAssertEqual(lifecycle.requestTeardown(), .alreadyDraining(generation: gen1))
    XCTAssertFalse(lifecycle.pendingActivation)
    XCTAssertEqual(lifecycle.finishTeardown(generation: gen1), .idle)
    XCTAssertTrue(lifecycle.isHeadless)

    // Hide -> show -> finish teardown restarts cleanly on the next generation.
    guard case .start(let gen2) = lifecycle.requestStart() else {
      return XCTFail("expected start")
    }
    XCTAssertTrue(lifecycle.markRunning(generation: gen2))
    XCTAssertEqual(lifecycle.requestTeardown(), .begin(generation: gen2))
    XCTAssertEqual(lifecycle.requestStart(), .queuedBehindTeardown(generation: gen2))
    XCTAssertEqual(lifecycle.finishTeardown(generation: gen2), .restart(generation: gen2 + 1))
    XCTAssertEqual(lifecycle.state, .starting(generation: gen2 + 1))
  }

  func testStaleGenerationCallbacksAreIgnored() {
    var lifecycle = MainEngineLifecycle()
    let gen1 = lifecycle.adoptRunningEngine()
    XCTAssertEqual(lifecycle.requestTeardown(), .begin(generation: gen1))
    XCTAssertEqual(lifecycle.finishTeardown(generation: gen1 + 99), .ignoredStale)
    XCTAssertEqual(lifecycle.state, .draining(generation: gen1))

    XCTAssertEqual(lifecycle.finishTeardown(generation: gen1), .idle)
    guard case .start(let gen2) = lifecycle.requestStart() else {
      return XCTFail("expected start")
    }
    XCTAssertFalse(lifecycle.markRunning(generation: gen1))
    XCTAssertEqual(lifecycle.state, .starting(generation: gen2))
    XCTAssertEqual(lifecycle.abortStart(generation: gen1), .ignoredStale)
    XCTAssertEqual(lifecycle.state, .starting(generation: gen2))
    XCTAssertTrue(lifecycle.markRunning(generation: gen2))
  }

  func testTerminatePreemptsQueuedActivation() {
    var lifecycle = MainEngineLifecycle()
    let gen1 = lifecycle.adoptRunningEngine()
    XCTAssertEqual(lifecycle.requestTeardown(), .begin(generation: gen1))
    XCTAssertEqual(lifecycle.requestStart(), .queuedBehindTeardown(generation: gen1))

    // Not yet headless because teardown is still in flight.
    XCTAssertFalse(lifecycle.requestTermination())
    XCTAssertFalse(lifecycle.pendingActivation)
    XCTAssertEqual(lifecycle.requestStart(), .ignoredTerminating)
    XCTAssertEqual(lifecycle.finishTeardown(generation: gen1), .terminate)
    XCTAssertTrue(lifecycle.isHeadless)
    XCTAssertEqual(lifecycle.requestStart(), .ignoredTerminating)
  }

  func testAbortStartReturnsToHeadlessWithoutLeakingGeneration() {
    var lifecycle = MainEngineLifecycle()
    guard case .start(let gen1) = lifecycle.requestStart() else {
      return XCTFail("expected start")
    }
    XCTAssertEqual(lifecycle.abortStart(generation: gen1), .idle)
    XCTAssertTrue(lifecycle.isHeadless)
    guard case .start(let gen2) = lifecycle.requestStart() else {
      return XCTFail("expected second start")
    }
    XCTAssertGreaterThan(gen2, gen1)
  }
}
