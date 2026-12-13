import AppKit

/// Sizes, fonts and timings used across the widget.
@MainActor
enum Style {
    static let headSize: CGFloat = 74
    static let cardWidth: CGFloat = 300
    static let cornerRadius: CGFloat = 14
    static let padding: CGFloat = 16

    static let headingFont = NSFont(name: "Baskerville-SemiBold", size: 17)
        ?? NSFont(name: "Baskerville", size: 17)
        ?? .systemFont(ofSize: 17, weight: .semibold)
    static let taskFont = NSFont(name: "Baskerville", size: 14) ?? .systemFont(ofSize: 14)
    static let summaryFont = NSFont(name: "Baskerville-Italic", size: 13)
        ?? NSFont(name: "Baskerville", size: 13) ?? .systemFont(ofSize: 13)

    /// One line of task text.
    static let lineHeight: CGFloat = ceil(NSLayoutManager().defaultLineHeight(for: taskFont))
    /// Extra space below the content: two lines of breathing room.
    static var breathingRoom: CGFloat { lineHeight * 2 }

    // Task row geometry.
    static let circleSize: CGFloat = 16
    static let circleGap: CGFloat = 8
    static let deleteWidth: CGFloat = 18
    static let rowVerticalInset: CGFloat = 3
    static var textWidth: CGFloat {
        cardWidth - padding * 2 - circleSize - circleGap - 4 - deleteWidth
    }

    static let hoverDelay: TimeInterval = 0.12
    static let collapseDelay: TimeInterval = 0.6
    static let dragThreshold: CGFloat = 3
}

/// A flipped plain container (top-left origin), handy for manual layout.
class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Cancellable delayed action on the main thread.
@MainActor
final class Debouncer {
    private var work: DispatchWorkItem?

    func schedule(after delay: TimeInterval, _ block: @escaping @MainActor () -> Void) {
        cancel()
        let item = DispatchWorkItem { MainActor.assumeIsolated { block() } }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func cancel() {
        work?.cancel()
        work = nil
    }

    var isScheduled: Bool { work != nil && work?.isCancelled == false }
}

/// Moves a window by dragging, but only after the pointer moves past a small threshold,
/// so a plain click stays a click.
@MainActor
final class WindowDragger {
    weak var window: NSWindow?
    var onBegan: (() -> Void)?
    var onEnded: (() -> Void)?

    private var startMouse: NSPoint = .zero
    private var startOrigin: NSPoint = .zero
    private(set) var isDragging = false
    private var isTracking = false

    func mouseDown() {
        guard let window else { return }
        startMouse = NSEvent.mouseLocation
        startOrigin = window.frame.origin
        isDragging = false
        isTracking = true
    }

    func mouseDragged() {
        guard isTracking, let window else { return }
        let p = NSEvent.mouseLocation
        let dx = p.x - startMouse.x, dy = p.y - startMouse.y
        if !isDragging {
            guard hypot(dx, dy) > Style.dragThreshold else { return }
            isDragging = true
            onBegan?()
        }
        window.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
    }

    /// Returns true if the press turned into a drag.
    @discardableResult
    func mouseUp() -> Bool {
        let dragged = isDragging
        isTracking = false
        isDragging = false
        if dragged { onEnded?() }
        return dragged
    }
}

extension CGImage {
    var nsImage: NSImage { NSImage(cgImage: self, size: NSSize(width: width, height: height)) }
}
