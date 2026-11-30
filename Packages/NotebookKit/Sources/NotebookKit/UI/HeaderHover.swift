#if os(macOS)
import Foundation

/// The window's header (traffic lights and toolbar) in Show on Hover: hidden until the pointer is anywhere over where
/// it shows, the window's whole width from its top edge to the header's bottom, then shown until the pointer has been
/// off it for a moment. It stays while a menu or popover is out, as one opened from the toolbar is. Distances are from
/// the window's top edge, negative above it.
@MainActor
final class HeaderHover {
    static let fade: TimeInterval = 0.24

    private(set) var isShown = false {
        didSet { if isShown != oldValue { onChange(isShown) } }
    }
    var onChange: (Bool) -> Void = { _ in }
    /// Where the pointer is now, for when events were missed while a menu tracked it.
    var pointer: () -> CGFloat? = { nil }
    /// A menu or popover is out, and the header stays for it.
    var holdsOpen: () -> Bool = { false }
    /// How tall the header is: the title bar and the toolbar, as the window has them (`HeaderZoneView`).
    var headerHeight: CGFloat = 52
    private let grace: TimeInterval
    private var leaving: Timer?

    init(grace: TimeInterval = 0.3) {
        self.grace = grace
    }

    private func isOverHeader(_ y: CGFloat) -> Bool {
        y >= 0 && y <= headerHeight
    }

    /// The pointer moved over the header's place.
    func moved(fromTop y: CGFloat) {
        guard isOverHeader(y) else { return }
        stopLeaving()
        isShown = true
    }

    /// The pointer came over the header's place.
    func entered() {
        stopLeaving()
        isShown = true
    }

    /// The pointer left the header's place. Through the top edge it may have skipped it in one move, as a quick flick
    /// to the top of the screen does, and that shows the header too.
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
        if let y = pointer(), isOverHeader(y) { return }
        isShown = false
    }
}
#endif
