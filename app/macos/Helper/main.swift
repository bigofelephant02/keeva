import AppKit
import Darwin
import Dispatch
import Foundation

func forwardFrames(from input: Int32, to output: Int32) -> Never {
  do {
    while let frame = try LocalIPCTransport.readFrame(from: input) {
      try LocalIPCTransport.writeFrame(frame, to: output)
    }
    exit(EXIT_SUCCESS)
  } catch {
    exit(EXIT_FAILURE)
  }
}

func isAppRunning() -> Bool {
  NSRunningApplication.runningApplications(withBundleIdentifier: LocalIPCTransport.Peer.app.rawValue)
    .contains { !$0.isTerminated }
}

func launchSiblingApp() -> Bool {
  guard let executable = Bundle.main.executableURL,
        let app = LocalIPCTransport.resolveSiblingAppBundleURL(helperExecutableURL: executable),
        (try? LocalIPCTransport.verifySiblingAppBundle(at: app)) != nil else { return false }
  let configuration = NSWorkspace.OpenConfiguration()
  configuration.activates = true
  configuration.createsNewApplicationInstance = false
  let completed = DispatchSemaphore(value: 0)
  var launched = false
  NSWorkspace.shared.openApplication(at: app, configuration: configuration) { application, error in
    launched = application != nil && error == nil
    completed.signal()
  }
  return completed.wait(timeout: .now() + 5) == .success && launched
}

func writeStatus(_ reason: LocalIPCTransport.HostStatusReason) throws {
  try LocalIPCTransport.writeFrame(LocalIPCTransport.hostStatusFrame(reason: reason), to: STDOUT_FILENO)
}

signal(SIGPIPE, SIG_IGN)
do {
  guard let first = try LocalIPCTransport.readFrame(from: STDIN_FILENO) else { exit(EXIT_SUCCESS) }
  let launch = LocalIPCTransport.isLaunchCommand(first)
  var connection = try? LocalIPCTransport.connect(endpoint: "ipc.sock")
  if connection == nil && launch {
    let wasRunning = isAppRunning()
    if !launchSiblingApp() && !wasRunning {
      try writeStatus(.launchFailed)
      exit(EXIT_SUCCESS)
    }
    let deadline = DispatchTime.now().uptimeNanoseconds + (wasRunning ? 450_000_000 : 8_000_000_000)
    while connection == nil && DispatchTime.now().uptimeNanoseconds < deadline {
      usleep(150_000)
      connection = try? LocalIPCTransport.connect(endpoint: "ipc.sock")
    }
  }
  guard let connection else {
    try writeStatus(isAppRunning() ? .serviceDisabled : (launch ? .launchFailed : .appNotRunning))
    exit(EXIT_SUCCESS)
  }
  if launch {
    try writeStatus(.ready)
  } else {
    try LocalIPCTransport.writeFrame(first, to: connection)
  }
  DispatchQueue.global().async {
    forwardFrames(from: connection, to: STDOUT_FILENO)
  }
  forwardFrames(from: STDIN_FILENO, to: connection)
} catch {
  exit(EXIT_FAILURE)
}
