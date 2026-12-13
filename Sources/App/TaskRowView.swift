import AppKit

@MainActor
protocol TaskRowDelegate: AnyObject {
    func rowDidRequestEdit(_ row: TaskRowView)
    func row(_ row: TaskRowView, didChangeText text: String)
    func rowDidEndEditing(_ row: TaskRowView, text: String)
    func rowDidToggle(_ row: TaskRowView)
    func rowDidDelete(_ row: TaskRowView)
}

/// One task: a completion circle, the text (rendered label, or an edit field while editing),
/// and a delete × that appears on hover. A row with no `taskID` is an unsaved draft.
final class TaskRowView: NSView, NSTextFieldDelegate {
    let taskID: UUID?
    let categoryID: UUID
    weak var delegate: TaskRowDelegate?

    private let circle = CircleButton()
    private let label = ClickableLabel(wrappingLabelWithString: "")
    private let field = EditField()
    private let deleteButton = NSButton()
    private let textStack = NSStackView()

    private(set) var text = ""
    private(set) var isDone = false
    private var hoverArea: NSTrackingArea?

    var isDraft: Bool { taskID == nil }
    var isEditing: Bool { field.currentEditor() != nil }

    init(taskID: UUID?, categoryID: UUID) {
        self.taskID = taskID
        self.categoryID = categoryID
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func build() {
        circle.translatesAutoresizingMaskIntoConstraints = false
        circle.isDraft = isDraft
        circle.onClick = { [weak self] in
            guard let self, !self.isDraft else { return }
            self.delegate?.rowDidToggle(self)
        }
        circle.setAccessibilityLabel("Complete")

        label.font = Style.taskFont
        label.preferredMaxLayoutWidth = Style.textWidth
        label.maximumNumberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.isSelectable = false
        label.onClick = { [weak self] in
            guard let self else { return }
            self.delegate?.rowDidRequestEdit(self)
        }

        field.font = Style.taskFont
        field.delegate = self
        field.preferredMaxLayoutWidth = Style.textWidth
        field.isHidden = true
        if isDraft { field.placeholderString = "New task" }

        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 0
        textStack.detachesHiddenViews = true
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.addArrangedSubview(label)
        textStack.addArrangedSubview(field)

        deleteButton.translatesAutoresizingMaskIntoConstraints = false
        deleteButton.isBordered = false
        deleteButton.bezelStyle = .inline
        deleteButton.attributedTitle = NSAttributedString(string: "×", attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        deleteButton.target = self
        deleteButton.action = #selector(deleteClicked)
        deleteButton.isHidden = true
        deleteButton.setAccessibilityLabel("Delete task")
        deleteButton.toolTip = "Delete"

        addSubview(circle)
        addSubview(textStack)
        addSubview(deleteButton)

        let firstLineCenter = Style.rowVerticalInset + Style.lineHeight / 2
        NSLayoutConstraint.activate([
            circle.leadingAnchor.constraint(equalTo: leadingAnchor),
            circle.widthAnchor.constraint(equalToConstant: Style.circleSize),
            circle.heightAnchor.constraint(equalToConstant: Style.circleSize),
            circle.centerYAnchor.constraint(equalTo: topAnchor, constant: firstLineCenter),

            textStack.leadingAnchor.constraint(equalTo: circle.trailingAnchor, constant: Style.circleGap),
            textStack.widthAnchor.constraint(equalToConstant: Style.textWidth),
            textStack.topAnchor.constraint(equalTo: topAnchor, constant: Style.rowVerticalInset),
            textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Style.rowVerticalInset),
            label.widthAnchor.constraint(equalTo: textStack.widthAnchor),
            field.widthAnchor.constraint(equalTo: textStack.widthAnchor),

            deleteButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            deleteButton.widthAnchor.constraint(equalToConstant: Style.deleteWidth),
            deleteButton.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: Style.lineHeight + Style.rowVerticalInset * 2),
            widthAnchor.constraint(equalToConstant: Style.cardWidth - Style.padding * 2),
        ])
    }

    // MARK: Content

    /// Updates the shown text and state. The text is left alone while the user is typing.
    func configure(text: String, done: Bool) {
        self.isDone = done
        circle.isDone = done
        circle.setAccessibilityLabel(done ? "Restore" : "Complete")
        if !isEditing { self.text = text }
        renderLabel()
    }

    private func renderLabel() {
        var attrs: [NSAttributedString.Key: Any] = [.font: Style.taskFont]
        if isDone {
            attrs[.foregroundColor] = NSColor.secondaryLabelColor
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            attrs[.strikethroughColor] = NSColor.secondaryLabelColor
        } else {
            attrs[.foregroundColor] = NSColor.labelColor
        }
        label.attributedStringValue = NSAttributedString(string: text, attributes: attrs)
        field.textColor = isDone ? .secondaryLabelColor : .labelColor
    }

    // MARK: Editing

    /// Swaps the label for the edit field and focuses it with the cursor at the end.
    func beginEditing() {
        guard let window, !isEditing else { return }
        field.stringValue = text
        label.isHidden = true
        field.isHidden = false
        field.invalidateIntrinsicContentSize()
        window.makeFirstResponder(field)
        if let editor = field.currentEditor() {
            editor.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        }
    }

    /// Ends editing if this row is being edited (saves via the delegate).
    func finishEditing() {
        guard isEditing else { return }
        window?.makeFirstResponder(nil)
    }

    func controlTextDidChange(_ obj: Notification) {
        text = field.stringValue
        field.invalidateIntrinsicContentSize()
        delegate?.row(self, didChangeText: text)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        text = field.stringValue
        field.isHidden = true
        label.isHidden = false
        renderLabel()
        delegate?.rowDidEndEditing(self, text: text)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)),
             #selector(NSResponder.insertNewline(_:)):
            window?.makeFirstResponder(nil)
            return true
        default:
            return false
        }
    }

    // MARK: Hover and delete

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        if !isDraft { deleteButton.isHidden = false }
    }

    override func mouseExited(with event: NSEvent) {
        deleteButton.isHidden = true
    }

    @objc private func deleteClicked() {
        delegate?.rowDidDelete(self)
    }
}

/// The round completion control.
final class CircleButton: NSView {
    var isDone = false { didSet { needsDisplay = true } }
    var isDraft = false { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?
    private var pressed = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 1.5, dy: 1.5)
        let circle = NSBezierPath(ovalIn: rect)
        circle.lineWidth = 1.2
        if isDone {
            NSColor.secondaryLabelColor.setFill()
            circle.fill()
            let check = NSBezierPath()
            check.lineWidth = 1.6
            check.lineCapStyle = .round
            check.lineJoinStyle = .round
            let r = rect
            // AppKit's y axis points up here (this view is not flipped).
            check.move(to: NSPoint(x: r.minX + r.width * 0.27, y: r.minY + r.height * 0.52))
            check.line(to: NSPoint(x: r.minX + r.width * 0.44, y: r.minY + r.height * 0.33))
            check.line(to: NSPoint(x: r.minX + r.width * 0.74, y: r.minY + r.height * 0.68))
            NSColor.windowBackgroundColor.setStroke()
            check.stroke()
        } else {
            (isDraft ? NSColor.quaternaryLabelColor : (pressed ? NSColor.secondaryLabelColor : NSColor.tertiaryLabelColor)).setStroke()
            if isDraft { circle.setLineDash([2, 2], count: 2, phase: 0) }
            circle.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        pressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        pressed = false
        needsDisplay = true
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }
}

/// A rendered (non-editable) label that reports clicks.
final class ClickableLabel: NSTextField {
    var onClick: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }
}

/// A borderless, wrapping edit field whose height follows its text while typing.
final class EditField: NSTextField {
    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        isEditable = true
        isSelectable = true
        usesSingleLineMode = false
        maximumNumberOfLines = 0
        lineBreakMode = .byWordWrapping
        cell?.wraps = true
        cell?.isScrollable = false
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var intrinsicContentSize: NSSize {
        guard let cell else { return super.intrinsicContentSize }
        let width = preferredMaxLayoutWidth > 0 ? preferredMaxLayoutWidth : bounds.width
        let size = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude))
        return NSSize(width: NSView.noIntrinsicMetric, height: max(ceil(size.height), Style.lineHeight))
    }
}
