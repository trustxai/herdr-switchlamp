import CoreGraphics
import Foundation
// click <x> <y> [move-seconds] [count]: glide the cursor there, click (count 2 = double click).
let a = CommandLine.arguments
guard a.count >= 3, let x = Double(a[1]), let y = Double(a[2]) else { exit(2) }
let dur = a.count > 3 ? Double(a[3]) ?? 0.5 : 0.5
let count = a.count > 4 ? Int(a[4]) ?? 1 : 1
let from = CGEvent(source: nil)?.location ?? .zero
let to = CGPoint(x: x, y: y)
func post(_ t: CGEventType, _ at: CGPoint, _ n: Int64 = 1) {
    let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: at, mouseButton: .left)
    e?.setIntegerValueField(.mouseEventClickState, value: n)
    e?.post(tap: .cghidEventTap)
}
let steps = max(1, Int(dur * 60))
for i in 1...steps {
    let k = Double(i) / Double(steps), e = k < 0.5 ? 2 * k * k : 1 - pow(-2 * k + 2, 2) / 2
    post(.mouseMoved, CGPoint(x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e))
    usleep(useconds_t(1_000_000 / 60))
}
usleep(120_000)
for n in stride(from: 1, through: count, by: 1) {
    post(.leftMouseDown, to, Int64(n)); usleep(50_000)
    post(.leftMouseUp, to, Int64(n)); usleep(90_000)
}
