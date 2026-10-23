import AppKit
import SwiftUI

/// Where a page is scrolled to: the offset, the page's height and how much of it the window shows.
struct ScrollMetrics: Equatable {
    var top: Double
    var height: Double
    var view: Double

    static let zero = ScrollMetrics(top: 0, height: 0, view: 0)

    var scrollable: Bool { height > view + 1 }
    var maxTop: Double { max(0, height - view) }
}

/// The reading area's scroll bar, at the window's right edge past the right column: it shows and moves the focused
/// pane's page, and a wheel over it scrolls that page too. The page draws none of its own (style.css).
struct EdgeScroller: NSViewRepresentable {
    let pane: Pane
    /// Off while the pane shows a state message instead of its page.
    let enabled: Bool

    func makeNSView(context: Context) -> EdgeScrollerView { EdgeScrollerView() }

    func updateNSView(_ view: EdgeScrollerView, context: Context) {
        view.attach(pane, enabled: enabled)
    }
}

/// Drawn like the system's scroller: a thin knob that shows while the page scrolls or the pointer is near, and
/// widens under the pointer. With "Show scroll bars: Always" it stays.
final class EdgeScrollerView: NSView {
    private weak var pane: Pane?
    private var enabled = true
    private var metrics = ScrollMetrics.zero
    private var hovering = false
    /// While the knob is dragged: from the pointer to the knob's top.
    private var grab: Double?
    private var shown = false
    private var hideTimer: Timer?
    private var styleObserver: NSObjectProtocol?

    private static let inset: Double = 4
    private static let minKnob: Double = 28

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        alphaValue = 0
        styleObserver = NotificationCenter.default.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification,
                                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flash() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit {
        hideTimer?.invalidate()
        if let styleObserver { NotificationCenter.default.removeObserver(styleObserver) }
    }

    override var isFlipped: Bool { true }

    private var alwaysShown: Bool { NSScroller.preferredScrollerStyle == .legacy }
    private var active: Bool { enabled && metrics.scrollable }

    // MARK: Following the page

    func attach(_ pane: Pane, enabled: Bool) {
        let changed = pane !== self.pane || enabled != self.enabled
        if pane !== self.pane {
            if self.pane?.scroller === self { self.pane?.scroller = nil }
            self.pane = pane
            pane.scroller = self
        }
        self.enabled = enabled
        metrics = pane.scrollMetrics
        if changed { flash() }
    }

    func metricsChanged(_ metrics: ScrollMetrics, from pane: Pane) {
        guard pane === self.pane, metrics != self.metrics else { return }
        let scrolled = metrics.top != self.metrics.top
        self.metrics = metrics
        if scrolled { flash() } else { refresh() }
    }

    /// Shows the knob, then lets it fade once nothing happens for a moment.
    private func flash() {
        hideTimer?.invalidate()
        hideTimer = nil
        if active && !alwaysShown && !hovering && grab == nil {
            hideTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.fade() }
            }
        }
        refresh()
    }

    private func refresh() {
        needsDisplay = true
        let show = active && (alwaysShown || hovering || grab != nil || hideTimer != nil)
        guard show != shown else { return }
        shown = show
        NSAnimationContext.runAnimationGroup { context in
            context.duration = show ? 0.1 : 0.3
            animator().alphaValue = show ? 1 : 0
        }
    }

    private func fade() {
        hideTimer = nil
        refresh()
    }

    // MARK: Geometry

    private var track: NSRect { bounds.insetBy(dx: 0, dy: Self.inset) }

    private var knobHeight: Double {
        guard metrics.height > 0 else { return track.height }
        return min(track.height, max(Self.minKnob, track.height * metrics.view / metrics.height))
    }

    private var knobTop: Double {
        guard metrics.maxTop > 0 else { return track.minY }
        return track.minY + (track.height - knobHeight) * min(max(metrics.top / metrics.maxTop, 0), 1)
    }

    private var wide: Bool { hovering || grab != nil }

    private var knobRect: NSRect {
        let width: Double = wide ? 8 : 6
        return NSRect(x: bounds.maxX - 3 - width, y: knobTop, width: width, height: knobHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard active else { return }
        if wide {
            let lane = NSRect(x: bounds.maxX - 14, y: track.minY, width: 14, height: track.height)
            NSColor.labelColor.withAlphaComponent(0.05).setFill()
            NSBezierPath(roundedRect: lane, xRadius: 7, yRadius: 7).fill()
        }
        let knob = knobRect
        NSColor.labelColor.withAlphaComponent(wide ? 0.5 : 0.38).setFill()
        NSBezierPath(roundedRect: knob, xRadius: knob.width / 2, yRadius: knob.width / 2).fill()
    }

    // MARK: Mouse

    override func hitTest(_ point: NSPoint) -> NSView? {
        active ? super.hitTest(point) : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        flash()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        flash()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard active else { return }
        let y = convert(event.locationInWindow, from: nil).y
        let knob = knobRect
        if y >= knob.minY && y <= knob.maxY {
            grab = y - knob.minY
        } else if UserDefaults.standard.bool(forKey: "AppleScrollerPagingBehavior") {
            // "Jump to the spot that's clicked": the knob centers there and can be dragged on.
            grab = knobHeight / 2
            drag(to: y)
        } else {
            let page = metrics.view * 0.9
            scroll(to: metrics.top + (y < knob.minY ? -page : page))
        }
        refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        drag(to: convert(event.locationInWindow, from: nil).y)
    }

    override func mouseUp(with event: NSEvent) {
        grab = nil
        flash()
    }

    override func scrollWheel(with event: NSEvent) {
        if let pane { pane.web.view.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }

    private func drag(to y: Double) {
        guard let grab else { return }
        let room = track.height - knobHeight
        guard room > 0 else { return }
        scroll(to: (y - grab - track.minY) / room * metrics.maxTop)
    }

    private func scroll(to top: Double) {
        let top = min(max(top, 0), metrics.maxTop)
        metrics.top = top
        needsDisplay = true
        pane?.web.send(.scrollToOffset(top))
    }
}
