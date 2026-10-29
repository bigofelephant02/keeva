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
    print("PASS: expanded/restored frames fit usable display bounds")
  }
}
