import AppKit

/// The character head, drawn into a head-sized viewport. Press and move to drag the window.
final class HeadView: NSView {
    var image: CGImage? {
        didSet { needsDisplay = true }
    }
    var dragger: WindowDragger?
    /// A press that didn't become a drag.
    var onClick: (() -> Void)?
    var onMouseDown: (() -> Void)?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("OTAKU")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.interpolationQuality = .high
        // CGContext draws images bottom-up; undo the view's flip for the image.
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: bounds.size))
        ctx.restoreGState()
    }

    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
        dragger?.mouseDown()
    }

    override func mouseDragged(with event: NSEvent) {
        dragger?.mouseDragged()
    }

    override func mouseUp(with event: NSEvent) {
        let dragged = dragger?.mouseUp() ?? false
        if !dragged { onClick?() }
    }
}

/// Rounded card background in the system window colour (adapts to light and dark mode).
final class CardBackgroundView: NSView {
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: Style.cornerRadius, yRadius: Style.cornerRadius)
        NSColor.windowBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// The card's top strip: shows the title and is a drag handle for the window.
final class CardHeaderView: NSView {
    var dragger: WindowDragger?
    let titleLabel = PassthroughLabel(labelWithString: "OTAKU")
    let summaryLabel = PassthroughLabel(labelWithString: "")
    /// Small button next to the title that opens Change Character.
    let characterButton = NSButton()
    var onChangeCharacter: (() -> Void)?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        titleLabel.font = Style.headingFont
        titleLabel.textColor = .labelColor
        summaryLabel.font = Style.summaryFont
        summaryLabel.textColor = .secondaryLabelColor
        addSubview(titleLabel)
        addSubview(summaryLabel)

        characterButton.isBordered = false
        characterButton.bezelStyle = .inline
        characterButton.image = NSImage(systemSymbolName: "theatermasks", accessibilityDescription: "Change Character")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .regular))
        characterButton.imagePosition = .imageOnly
        characterButton.contentTintColor = .secondaryLabelColor
        characterButton.toolTip = "Change Character…"
        characterButton.target = self
        characterButton.action = #selector(changeCharacterClicked)
        addSubview(characterButton)
    }

    @objc private func changeCharacterClicked() { onChangeCharacter?() }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Places the labels beside the head, which sits on the left (or right, when mirrored).
    func layoutLabels(headOnRight: Bool) {
        titleLabel.sizeToFit()
        summaryLabel.sizeToFit()
        let textWidth = bounds.width - Style.headSize - Style.padding - 6
        let titleH = titleLabel.frame.height, summaryH = summaryLabel.frame.height
        let top = (bounds.height - titleH - summaryH) / 2
        let x = headOnRight ? Style.padding : Style.headSize + 6
        let titleW = min(titleLabel.frame.width, textWidth - 30)
        titleLabel.frame = NSRect(x: x, y: top, width: titleW, height: titleH)
        summaryLabel.frame = NSRect(x: x, y: top + titleH, width: textWidth, height: summaryH)
        characterButton.frame = NSRect(x: x + titleW + 4, y: top + (titleH - 22) / 2 + 1, width: 24, height: 22)
    }

    override func mouseDown(with event: NSEvent) { dragger?.mouseDown() }
    override func mouseDragged(with event: NSEvent) { dragger?.mouseDragged() }
    override func mouseUp(with event: NSEvent) { dragger?.mouseUp() }
}

/// A label that lets clicks fall through to the view behind it (so it can't block dragging).
final class PassthroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
