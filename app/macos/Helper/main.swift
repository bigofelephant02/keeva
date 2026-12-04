import Darwin
import Dispatch

// Each stream has a single writer. Either peer can disconnect while the other
// reader is blocked. Ending the helper closes both streams in that case.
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

signal(SIGPIPE, SIG_IGN)
do {
  let connection = try LocalIPCTransport.connect(endpoint: LocalIPCTransport.endpoint)
  DispatchQueue.global().async {
    forwardFrames(from: connection, to: STDOUT_FILENO)
  }
  forwardFrames(from: STDIN_FILENO, to: connection)
} catch {
  exit(EXIT_FAILURE)
}
