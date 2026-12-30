import AppKit
import SwiftUI

/// Animate a single visible subtree. A new trigger replaces an in-flight
/// entrance, without stacking animations or animating the page layout.
struct SectionEntrance<Selection: Equatable & Sendable>: ViewModifier {
    let trigger: Selection
    let forwards: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let direction: CGFloat = forwards ? 1 : -1
        let reduced = reduceMotion
        if #available(macOS 14, *) {
            content.keyframeAnimator(initialValue: CGFloat.zero, trigger: reduced ? nil : trigger) { page, progress in
                let t: CGFloat = reduced ? 0 : min(1, max(0, progress))
                page.offset(x: direction * t * 13)
                    .opacity(1 - 0.28 * t)
            } keyframes: { _ in
                MoveKeyframe(reduced ? 0 : 1)
                CubicKeyframe(0, duration: 0.25, startVelocity: reduced ? 0 : -7, endVelocity: 0)
            }
        } else {
            content
        }
    }
}

enum SectionSwipe {
    static func destination(start: Int, count: Int, delta: CGFloat) -> Int {
        guard count > 0, delta.isFinite, abs(delta) >= 30 else { return start }
        return min(count - 1, max(0, start + (delta < 0 ? 1 : -1)))
    }
}

/// The vertical scroll view keeps all vertical and diagonal scrolls. Scope
/// horizontal gestures to this view's visible bounds and ignore inertial tails.
struct HorizontalSwipeArea: NSViewRepresentable {
    let enabled: () -> Bool
    let change: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> Reader {
        let reader = Reader()
        reader.enabled = enabled
        reader.change = change
        return reader
    }
    func updateNSView(_ view: Reader, context: Context) {
        view.enabled = enabled
        view.change = change
    }
    static func dismantleNSView(_ view: Reader, coordinator: ()) { view.stop() }

    @MainActor final class Reader: NSView {
        var enabled: (() -> Bool)?
        var change: ((CGFloat, Bool) -> Void)?
        private var monitor: Any?
        private var distance: CGFloat = 0
        private var horizontal: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe]) { [weak self] event in
                guard let self, let window = self.window, event.window === window, self.enabled?() == true else { return event }
                return self.consume(event) ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            horizontal = nil
            distance = 0
        }

        private func consume(_ event: NSEvent) -> Bool {
            let inside = visibleRect.contains(convert(event.locationInWindow, from: nil))
            if event.type == .swipe {
                guard inside, event.deltaX != 0, horizontal == nil else { return false }
                change?(event.deltaX * 100, true)
                return true
            }
            guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty, !event.phase.isEmpty else { return false }
            if event.phase.contains(.began) {
                distance = 0
                horizontal = inside ? nil : false
            }
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                let handled = horizontal == true
                if handled { change?(event.phase.contains(.cancelled) ? 0 : distance, true) }
                horizontal = nil
                distance = 0
                return handled
            }
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            if horizontal == nil, inside, abs(dx) + abs(dy) > 0 {
                horizontal = abs(dx) > 1.35 * abs(dy)
            }
            guard horizontal == true else { return false }
            distance += dx
            change?(distance, false)
            return true
        }
    }
}
