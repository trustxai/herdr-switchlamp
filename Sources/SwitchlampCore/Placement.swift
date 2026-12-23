import CoreGraphics
import Foundation

/// Where the lamp, the pill and the preview go, so they open on the display the user is looking
/// at: the one that holds the window they came from. Each keeps its own place while that place
/// is on the same display. Screens are their visible frames, in AppKit coordinates (y up).
/// Decided without AppKit so it can be tested.
public enum Placement {
    /// The screen that holds the rect's center; with the center on none, the one it covers most;
    /// nil when it covers none.
    public static func screen(of rect: CGRect, in screens: [CGRect]) -> Int? {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        if let i = screens.firstIndex(where: { $0.contains(center) }) { return i }
        let area = { (s: CGRect) -> CGFloat in
            let r = s.intersection(rect)
            return r.isNull ? 0 : r.width * r.height
        }
        guard let best = screens.indices.max(by: { area(screens[$0]) < area(screens[$1]) }),
              area(screens[best]) > 0 else { return nil }
        return best
    }

    /// The screen of a saved top-left corner: the one holding a point just inside it.
    public static func screen(ofTopLeft p: CGPoint, in screens: [CGRect]) -> Int? {
        screens.firstIndex { $0.contains(CGPoint(x: p.x + 10, y: p.y - 10)) }
    }

    /// Where the lamp opens when it expands from the pill: its own saved top-left when that is
    /// on the pill's screen, else the pill's top-left; in both cases moved inside that screen.
    /// Nil when the pill is on no screen: the lamp keeps its place.
    public static func lampTopLeft(pill: CGRect, saved: CGPoint?, size: CGSize, screens: [CGRect]) -> CGPoint? {
        guard let i = screen(of: pill, in: screens) else { return nil }
        let v = screens[i]
        var tl = CGPoint(x: pill.minX, y: pill.maxY)
        if let s = saved, screen(ofTopLeft: s, in: screens) == i { tl = s }
        return inside(CGRect(x: tl.x, y: tl.y - size.height, width: size.width, height: size.height), v)
    }

    /// True when the pill's saved place is on the lamp's screen: collapsing puts it there.
    /// Otherwise it goes to the lamp's top-left.
    public static func pillKeepsPlace(lamp: CGRect, saved: CGPoint?, screens: [CGRect]) -> Bool {
        guard let s = saved, let i = screen(of: lamp, in: screens) else { return false }
        return screen(ofTopLeft: s, in: screens) == i
    }

    /// True when the preview's saved frame is on the lamp's screen: it opens there. Otherwise it
    /// opens next to the lamp.
    public static func previewKeepsPlace(lamp: CGRect, saved: CGRect?, screens: [CGRect]) -> Bool {
        guard let f = saved, let i = screen(of: lamp, in: screens) else { return false }
        return screen(of: f, in: screens) == i
    }

    /// The top-left corner of `r` once moved inside `v` (left and top edges win when it does not fit).
    static func inside(_ r: CGRect, _ v: CGRect) -> CGPoint {
        var x = r.minX, y = r.minY
        if r.maxX > v.maxX { x = v.maxX - r.width }
        if x < v.minX { x = v.minX }
        if y < v.minY { y = v.minY }
        if y + r.height > v.maxY { y = v.maxY - r.height }
        return CGPoint(x: x, y: y + r.height)
    }
}
