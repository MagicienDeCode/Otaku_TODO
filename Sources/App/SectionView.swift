import AppKit

@MainActor
protocol SectionDelegate: AnyObject {
    func sectionDidRequestAdd(_ section: SectionView)
    func sectionDidRequestRename(_ section: SectionView)
    func section(_ section: SectionView, didChangeName name: String)
    func sectionDidEndRename(_ section: SectionView, name: String, original: String)
    func sectionDidRequestDelete(_ section: SectionView)
}

/// One category: a heading (click to rename; hover shows × to delete; + adds a task),
/// then its tasks. Row order: open tasks, the draft row (if any), then completed tasks.
final class SectionView: NSView, NSTextFieldDelegate {
    let categoryID: UUID
    weak var rowDelegate: TaskRowDelegate?
    weak var delegate: SectionDelegate?

    private let headerRow = HoverTrackingView()
    private let titleLabel = ClickableLabel(labelWithString: "")
    private let nameField = HeadingField()
    private let removeButton = NSButton()
    private let addButton = NSButton()
    private let rowsStack = NSStackView()
    private var rows: [UUID: TaskRowView] = [:]
    private(set) var draftRow: TaskRowView?
    private var lastTasks: [TaskItem] = []

    private(set) var name = ""
    private var nameBeforeRename = ""
    var isRenaming: Bool { nameField.currentEditor() != nil }

    init(categoryID: UUID) {
        self.categoryID = categoryID
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    static var headerHeight: CGFloat {
        ceil(NSLayoutManager().defaultLineHeight(for: Style.headingFont)) + 4
    }

    private func build() {
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.onHover = { [weak self] inside in self?.setHeaderHover(inside) }

        titleLabel.font = Style.headingFont
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.usesSingleLineMode = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.toolTip = "Click to rename"
        titleLabel.onClick = { [weak self] in
            guard let self else { return }
            self.delegate?.sectionDidRequestRename(self)
        }

        nameField.delegate = self
        nameField.isHidden = true
        nameField.placeholderString = "Category name"

        removeButton.translatesAutoresizingMaskIntoConstraints = false
        removeButton.isBordered = false
        removeButton.bezelStyle = .inline
        removeButton.attributedTitle = NSAttributedString(string: "×", attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        removeButton.target = self
        removeButton.action = #selector(removeClicked)
        removeButton.isHidden = true
        removeButton.setAccessibilityLabel("Delete category")

        addButton.translatesAutoresizingMaskIntoConstraints = false
        addButton.isBordered = false
        addButton.bezelStyle = .inline
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        addButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "Add task")?
            .withSymbolConfiguration(config)
        addButton.contentTintColor = .secondaryLabelColor
        addButton.imagePosition = .imageOnly
        addButton.target = self
        addButton.action = #selector(addClicked)

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 0
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        headerRow.addSubview(titleLabel)
        headerRow.addSubview(nameField)
        headerRow.addSubview(removeButton)
        headerRow.addSubview(addButton)
        addSubview(headerRow)
        addSubview(rowsStack)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: topAnchor),
            headerRow.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerRow.heightAnchor.constraint(equalToConstant: Self.headerHeight),

            titleLabel.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            // The × sits just right of the name; long names truncate to leave room for it.
            removeButton.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 2),
            removeButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            removeButton.widthAnchor.constraint(equalToConstant: 18),
            removeButton.heightAnchor.constraint(equalToConstant: 20),
            removeButton.trailingAnchor.constraint(lessThanOrEqualTo: addButton.leadingAnchor, constant: -4),

            nameField.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor, constant: -2),
            nameField.trailingAnchor.constraint(equalTo: addButton.leadingAnchor, constant: -8),
            nameField.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            addButton.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            addButton.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),
            addButton.widthAnchor.constraint(equalToConstant: Style.deleteWidth + 4),
            addButton.heightAnchor.constraint(equalToConstant: 22),

            rowsStack.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 2),
            rowsStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rowsStack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    // MARK: Heading

    func configure(name newName: String) {
        if !isRenaming { name = newName }
        titleLabel.stringValue = name
        addButton.toolTip = "New \(name) task"
        removeButton.toolTip = "Delete \(name)"
        setAccessibilityLabel(name)
    }

    /// For snapshots: show the heading as if hovered (× visible).
    func simulateHover(_ inside: Bool) { setHeaderHover(inside) }

    private func setHeaderHover(_ inside: Bool) {
        removeButton.isHidden = !inside || isRenaming
    }

    /// Swaps the heading for an edit field with the name selected.
    func beginRename() {
        guard let window, !isRenaming else { return }
        nameBeforeRename = name
        nameField.stringValue = name
        titleLabel.isHidden = true
        removeButton.isHidden = true
        nameField.isHidden = false
        window.makeFirstResponder(nameField)
        nameField.currentEditor()?.selectAll(nil)
    }

    func controlTextDidChange(_ obj: Notification) {
        name = nameField.stringValue
        delegate?.section(self, didChangeName: name)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        name = nameField.stringValue
        nameField.isHidden = true
        titleLabel.isHidden = false
        titleLabel.stringValue = name
        delegate?.sectionDidEndRename(self, name: name, original: nameBeforeRename)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.insertNewline(_:)):
            window?.makeFirstResponder(nil)
            return true
        default:
            return false
        }
    }

    @objc private func addClicked() { delegate?.sectionDidRequestAdd(self) }
    @objc private func removeClicked() { delegate?.sectionDidRequestDelete(self) }

    // MARK: Rows

    var allRows: [TaskRowView] {
        rowsStack.arrangedSubviews.compactMap { $0 as? TaskRowView }
    }

    func row(for id: UUID) -> TaskRowView? { rows[id] }

    /// Reuses existing rows by id so a row being edited keeps its field and focus.
    func update(with tasks: [TaskItem]) {
        lastTasks = tasks
        var seen = Set<UUID>()
        for task in tasks {
            seen.insert(task.id)
            let row = rows[task.id] ?? makeRow(task.id)
            row.configure(text: task.text, done: task.done)
        }
        for (id, row) in rows where !seen.contains(id) {
            rowsStack.removeArrangedSubview(row)
            row.removeFromSuperview()
            rows[id] = nil
        }
        arrange()
    }

    private func makeRow(_ id: UUID) -> TaskRowView {
        let row = TaskRowView(taskID: id, categoryID: categoryID)
        row.delegate = rowDelegate
        rows[id] = row
        return row
    }

    private func arrange() {
        let open = lastTasks.filter { !$0.done }.compactMap { rows[$0.id] }
        let done = lastTasks.filter { $0.done }.compactMap { rows[$0.id] }
        var desired: [NSView] = open
        if let draftRow { desired.append(draftRow) }
        desired.append(contentsOf: done)

        let current = rowsStack.arrangedSubviews
        guard current.count != desired.count || zip(current, desired).contains(where: { $0 !== $1 }) else { return }
        for (index, view) in desired.enumerated() {
            let arranged = rowsStack.arrangedSubviews
            if index < arranged.count, arranged[index] === view { continue }
            if arranged.contains(where: { $0 === view }) {
                rowsStack.removeArrangedSubview(view)
            }
            rowsStack.insertArrangedSubview(view, at: index)
        }
        for view in rowsStack.arrangedSubviews where !desired.contains(where: { $0 === view }) {
            rowsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    /// Opens a draft row after the open tasks (the position a new task will take).
    @discardableResult
    func showDraft() -> TaskRowView {
        if let draftRow { return draftRow }
        let row = TaskRowView(taskID: nil, categoryID: categoryID)
        row.delegate = rowDelegate
        row.configure(text: "", done: false)
        draftRow = row
        arrange()
        return row
    }

    func removeDraft(_ row: TaskRowView) {
        guard draftRow === row else { return }
        draftRow = nil
        rowsStack.removeArrangedSubview(row)
        row.removeFromSuperview()
    }
}

/// The invisible row at the end of the card: shows "+" on hover; click to name a new category.
final class AddCategoryRow: NSView, NSTextFieldDelegate {
    var onBegin: (() -> Void)?
    var onEnd: ((String) -> Void)?

    private let plusLabel = PassthroughLabel(labelWithString: "+")
    private let field = HeadingField()
    private var area: NSTrackingArea?
    private var hovering = false

    var isEditing: Bool { field.currentEditor() != nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        plusLabel.font = Style.headingFont
        plusLabel.textColor = .secondaryLabelColor
        plusLabel.translatesAutoresizingMaskIntoConstraints = false
        plusLabel.isHidden = true
        field.delegate = self
        field.isHidden = true
        field.placeholderString = "New"
        addSubview(plusLabel)
        addSubview(field)
        toolTip = "Add a category"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Add category")
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: SectionView.headerHeight),
            widthAnchor.constraint(equalToConstant: Style.cardWidth - Style.padding * 2),
            plusLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            plusLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -2),
            field.trailingAnchor.constraint(equalTo: trailingAnchor),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; refresh() }
    override func mouseExited(with event: NSEvent) { hovering = false; refresh() }

    override func mouseDown(with event: NSEvent) {
        if !isEditing { onBegin?() }
    }

    override func accessibilityPerformPress() -> Bool {
        onBegin?()
        return true
    }

    private func refresh() {
        plusLabel.isHidden = !hovering || isEditing
    }

    /// For snapshots: show the row as if hovered.
    func simulateHover(_ inside: Bool) { hovering = inside; refresh() }

    /// Shows a heading-style field for the new category's name.
    func beginEditing() {
        guard let window, !isEditing else { return }
        field.stringValue = ""
        field.isHidden = false
        plusLabel.isHidden = true
        window.makeFirstResponder(field)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        let text = field.stringValue
        field.stringValue = ""
        field.isHidden = true
        refresh()
        onEnd?(text)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.insertNewline(_:)):
            window?.makeFirstResponder(nil)
            return true
        default:
            return false
        }
    }
}

/// Single-line, borderless field in the heading font (category names).
final class HeadingField: NSTextField {
    override init(frame: NSRect) {
        super.init(frame: frame)
        font = Style.headingFont
        isBordered = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        isEditable = true
        isSelectable = true
        usesSingleLineMode = true
        lineBreakMode = .byTruncatingTail
        cell?.wraps = false
        cell?.isScrollable = true
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// A plain view that reports when the pointer enters or leaves it (works while OTAKU is inactive).
final class HoverTrackingView: NSView {
    var onHover: ((Bool) -> Void)?
    private var area: NSTrackingArea?

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}
