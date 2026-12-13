import AppKit

/// The card's scrollable body: one section per category, then the hidden "add category" row.
final class CardContentView: FlippedView {
    private(set) var sections: [SectionView] = []
    let addCategoryRow = AddCategoryRow()
    private let stack = NSStackView()
    private weak var rowDelegate: TaskRowDelegate?
    private weak var sectionDelegate: SectionDelegate?
    static let topInset: CGFloat = 2
    static let sectionSpacing: CGFloat = 12
    static let addRowSpacing: CGFloat = 4

    init(rowDelegate: TaskRowDelegate, sectionDelegate: SectionDelegate) {
        self.rowDelegate = rowDelegate
        self.sectionDelegate = sectionDelegate
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Self.sectionSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(addCategoryRow)
        addSubview(stack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Style.cardWidth),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: Self.topInset),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Style.padding),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Style.padding),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Matches the sections to `categories` (same order), reusing existing section views by id
    /// so a heading or task being edited keeps its focus.
    func reload(categories: [TaskCategory]) {
        var byID: [UUID: SectionView] = [:]
        for s in sections { byID[s.categoryID] = s }
        var next: [SectionView] = []
        for category in categories {
            let section = byID.removeValue(forKey: category.id) ?? makeSection(category.id)
            section.configure(name: category.name)
            next.append(section)
        }
        for gone in byID.values {
            stack.removeArrangedSubview(gone)
            gone.removeFromSuperview()
        }
        sections = next
        let desired: [NSView] = next + [addCategoryRow]
        if stack.arrangedSubviews.count != desired.count
            || zip(stack.arrangedSubviews, desired).contains(where: { $0 !== $1 }) {
            for (index, view) in desired.enumerated() {
                let arranged = stack.arrangedSubviews
                if index < arranged.count, arranged[index] === view { continue }
                if arranged.contains(where: { $0 === view }) { stack.removeArrangedSubview(view) }
                stack.insertArrangedSubview(view, at: index)
            }
        }
        for s in next { stack.setCustomSpacing(Self.sectionSpacing, after: s) }
        if let last = next.last { stack.setCustomSpacing(Self.addRowSpacing, after: last) }
    }

    private func makeSection(_ id: UUID) -> SectionView {
        let section = SectionView(categoryID: id)
        section.rowDelegate = rowDelegate
        section.delegate = sectionDelegate
        section.widthAnchor.constraint(equalToConstant: Style.cardWidth - Style.padding * 2).isActive = true
        return section
    }

    func section(for id: UUID) -> SectionView? {
        sections.first { $0.categoryID == id }
    }

    /// Height of the sections plus the add-category row, without any breathing room.
    var contentHeight: CGFloat {
        layoutSubtreeIfNeeded()
        return ceil(stack.fittingSize.height + Self.topInset)
    }
}

/// A scroll view that never shows scrollers but still scrolls with the trackpad or wheel.
final class HiddenScrollerScrollView: NSScrollView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        hasVerticalScroller = false
        hasHorizontalScroller = false
        drawsBackground = false
        borderType = .noBorder
        verticalScrollElasticity = .none
        horizontalScrollElasticity = .none
        automaticallyAdjustsContentInsets = false
        contentInsets = NSEdgeInsetsZero
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func scrollWheel(with event: NSEvent) {
        // Only scroll when the content is actually taller than the view.
        guard let doc = documentView, doc.frame.height > contentView.bounds.height + 0.5 else {
            nextResponder?.scrollWheel(with: event)
            return
        }
        super.scrollWheel(with: event)
    }
}

/// The window's root view. Reports when the pointer enters or leaves the widget.
final class WidgetRootView: FlippedView {
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?
    var onMouseDown: (() -> Void)?
    private var area: NSTrackingArea?

    override func mouseDown(with event: NSEvent) { onMouseDown?() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseExited(with event: NSEvent) { onExit?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
