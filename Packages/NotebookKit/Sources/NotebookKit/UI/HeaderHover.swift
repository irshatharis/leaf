#if os(macOS)
import Foundation

/// The window's header (traffic lights and toolbar) in Show on Hover: hidden until the pointer reaches the window's top
/// edge anywhere along it, then shown until the pointer has been off the header for a moment. It stays while a menu or
/// popover is out, as one opened from the toolbar is. Distances are from the window's top edge, negative above it.
@MainActor
final class HeaderHover {
    /// How near the top edge the pointer shows the header.
    static let edge: CGFloat = 8
    /// How far below the header the pointer may stray before it counts as gone.
    static let margin: CGFloat = 12
    static let fade: TimeInterval = 0.24

    private(set) var isShown = false {
        didSet { if isShown != oldValue { onChange(isShown) } }
    }
    var onChange: (Bool) -> Void = { _ in }
    /// Where the pointer is now, for when events were missed while a menu tracked it.
    var pointer: () -> CGFloat? = { nil }
    /// A menu or popover is out, and the header stays for it.
    var holdsOpen: () -> Bool = { false }
    /// The strip watched along the top: the header's height and a little more.
    var headerHeight: CGFloat = 52
    var zoneHeight: CGFloat { headerHeight + Self.margin }
    private let grace: TimeInterval
    private var leaving: Timer?

    init(grace: TimeInterval = 0.3) {
        self.grace = grace
    }

    /// The pointer moved within the strip watched along the top.
    func moved(fromTop y: CGFloat) {
        if isShown {
            stopLeaving()
        } else if y <= Self.edge {
            isShown = true
        }
    }

    func entered() {
        if isShown { stopLeaving() }
    }

    /// The pointer left the strip. Through the top edge it may have skipped the last points below it in one move, as a
    /// quick flick to the top of the screen does, and that shows the header too.
    func exited(fromTop y: CGFloat) {
        if !isShown, y < 0 { isShown = true }
        if isShown { startLeaving() }
    }

    /// Hidden at once, with no grace: the header went back to always shown, or the window closed.
    func reset() {
        stopLeaving()
        isShown = false
    }

    private func startLeaving() {
        stopLeaving()
        // In the default run loop mode only, so it waits while a menu tracks the pointer.
        let timer = Timer(timeInterval: grace, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.left() }
        }
        RunLoop.main.add(timer, forMode: .default)
        leaving = timer
    }

    private func stopLeaving() {
        leaving?.invalidate()
        leaving = nil
    }

    private func left() {
        leaving = nil
        if holdsOpen() { return startLeaving() }
        if let y = pointer(), y >= 0, y <= zoneHeight { return }
        isShown = false
    }
}
#endif
