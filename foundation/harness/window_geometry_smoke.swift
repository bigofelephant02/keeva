import Foundation
import CoreGraphics

@main struct WindowGeometrySmoke {
  static func main() {
    let visible = CGRect(x: 0, y: 40, width: 1512, height: 900)
    let expanded = fittedWindowFrame(CGRect(x: 496, y: 100, width: 1120, height: 800), in: visible)
    precondition(expanded == CGRect(x: 392, y: 100, width: 1120, height: 800))
    let valid = CGRect(x: 100, y: 100, width: 700, height: 600)
    precondition(fittedWindowFrame(valid, in: visible) == valid)
    let external = CGRect(x: -1280, y: -180, width: 1024, height: 768)
    let oversized = fittedWindowFrame(CGRect(x: 500, y: 400, width: 1120, height: 900), in: external)
    precondition(oversized == external)
    let below = fittedWindowFrame(CGRect(x: -2000, y: -1000, width: 700, height: 600), in: external)
    precondition(below.origin == external.origin)
    precondition(external.contains(below))
    var gate = WindowPresentationGate()
    precondition(gate.begin(compact: true, currentCompact: true) == nil)
    let unlock = gate.begin(compact: false, currentCompact: true)!
    precondition(gate.begin(compact: false, currentCompact: false) == unlock)
    let standard = CGSize(width: 1120, height: 760)
    let compact = CGSize(width: 520, height: 620)
    precondition(!gate.accept(id: unlock, compact: false, rendered: compact, current: standard))
    precondition(gate.id == unlock)
    let lock = gate.begin(compact: true, currentCompact: false)!
    precondition(lock != unlock)
    precondition(!gate.accept(id: unlock, compact: false, rendered: standard, current: standard))
    precondition(!gate.accept(id: lock, compact: false, rendered: compact, current: compact))
    precondition(!gate.accept(id: lock, compact: true, rendered: compact, current: CGSize(width: 600, height: 620)))
    precondition(gate.id == lock)
    precondition(gate.accept(id: lock, compact: true, rendered: compact, current: compact))
    precondition(gate.id == nil)
    precondition(!gate.accept(id: lock, compact: true, rendered: compact, current: compact))
    precondition(gate.begin(compact: true, currentCompact: true) == nil)
    print("PASS: display bounds and transition acknowledgement generation/viewport fencing")
  }
}
