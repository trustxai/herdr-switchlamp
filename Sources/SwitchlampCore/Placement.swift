import CoreGraphics
import Foundation

/// A display: its whole frame, which decides what is on it (the Dock's and the menu bar's strips
/// included), and its visible frame, where windows are moved to fit. AppKit coordinates (y up).
public struct Display: Equatable {
    public let frame: CGRect
    public let visible: CGRect

    public init(frame: CGRect, visible: CGRect) {
        self.frame = frame
        self.visible = visible
    }
}

/// Where the lamp, the pill and the preview go, so they open on the display the user is looking
/// at: the one that holds the window they came from. Each keeps its own place while that place
/// is on the same display. Decided without AppKit so it can be tested.
public enum Placement {
    /// The display that holds the rect's center; with the center on none, the one it covers
    /// most; nil when it covers none.
    public static func display(of rect: CGRect, in displays: [Display]) -> Int? {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        if let i = displays.firstIndex(where: { $0.frame.contains(center) }) { return i }
        let area = { (d: Display) -> CGFloat in
            let r = d.frame.intersection(rect)
            return r.isNull ? 0 : r.width * r.height
        }
        guard let best = displays.indices.max(by: { area(displays[$0]) < area(displays[$1]) }),
              area(displays[best]) > 0 else { return nil }
        return best
    }

    /// The display of a saved top-left corner: the one holding a point just inside it.
    public static func display(ofTopLeft p: CGPoint, in displays: [Display]) -> Int? {
        displays.firstIndex { $0.frame.contains(CGPoint(x: p.x + 10, y: p.y - 10)) }
    }

    /// Where the lamp opens when it expands from the pill: its own saved top-left when that is
    /// on the pill's display, else the pill's top-left; in both cases moved inside that display's
    /// visible frame. Nil when the pill is on no display: the lamp keeps its place.
    public static func lampTopLeft(pill: CGRect, saved: CGPoint?, size: CGSize, displays: [Display]) -> CGPoint? {
        guard let i = display(of: pill, in: displays) else { return nil }
        var tl = CGPoint(x: pill.minX, y: pill.maxY)
        if let s = saved, display(ofTopLeft: s, in: displays) == i { tl = s }
        return inside(CGRect(x: tl.x, y: tl.y - size.height, width: size.width, height: size.height), displays[i].visible)
    }

    /// True when the pill keeps its saved place on collapsing: that place is on the lamp's
    /// display, or the lamp is on none (nothing to follow). Otherwise it goes to the lamp's top-left.
    public static func pillKeepsPlace(lamp: CGRect, saved: CGPoint?, displays: [Display]) -> Bool {
        guard let s = saved else { return false }
        guard let i = display(of: lamp, in: displays) else { return true }
        return display(ofTopLeft: s, in: displays) == i
    }

    /// True when the preview opens at its saved frame: that frame is on the lamp's display, or
    /// the lamp is on none. Otherwise it opens next to the lamp.
    public static func previewKeepsPlace(lamp: CGRect, saved: CGRect?, displays: [Display]) -> Bool {
        guard let f = saved else { return false }
        guard let i = display(of: lamp, in: displays) else { return true }
        return display(of: f, in: displays) == i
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
