import AppKit

/// Borderless floating panel that shows on every Space and can take keyboard focus
/// without pulling the user away from the app they're in.
final class WidgetPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Style.headSize, height: Style.headSize),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Standard editing shortcuts, routed straight to the text field being edited
    /// (an accessory app's menu bar isn't shown, so don't rely on it).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if let key = event.charactersIgnoringModifiers?.lowercased(), flags.contains(.command) {
            var action: Selector?
            if flags == .command {
                switch key {
                case "x": action = #selector(NSText.cut(_:))
                case "c": action = #selector(NSText.copy(_:))
                case "v": action = #selector(NSText.paste(_:))
                case "a": action = #selector(NSText.selectAll(_:))
                case "z": action = Selector(("undo:"))
                default: break
                }
            } else if flags == [.command, .shift], key == "z" {
                action = Selector(("redo:"))
            }
            if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Runs the widget: collapsed head ⇄ expanded card, hover, dragging, remembered position,
/// and the task editing flow.
@MainActor
final class WidgetController: NSObject, NSWindowDelegate, TaskRowDelegate, SectionDelegate {
    let store: TaskStore
    let panel = WidgetPanel()

    private let defaults: UserDefaults
    private let root = WidgetRootView()
    private let background = CardBackgroundView()
    private let header = CardHeaderView()
    private let head = HeadView()
    private let scrollView = HiddenScrollerScrollView()
    private lazy var content = CardContentView(rowDelegate: self, sectionDelegate: self)

    /// Asks before a category and its tasks are deleted. Replaceable for tests.
    var confirmCategoryDeletion: (TaskCategory, Int) -> Bool = { WidgetController.askToDeleteCategory($0, taskCount: $1) }
    private var isShowingAlert = false
    private let dragger = WindowDragger()
    private let hoverTimer = Debouncer()
    private let collapseTimer = Debouncer()

    private(set) var isExpanded = false
    private var headOnRight = false
    private var holdOpen = false
    /// Bottom-left of the collapsed head, in screen coordinates.
    private var anchor: NSPoint = .zero

    private static let anchorXKey = "widget.anchor.x"
    private static let anchorYKey = "widget.anchor.y"

    init(store: TaskStore, defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        super.init()
        build()
        restorePosition()
        store.onChange = { [weak self] in self?.reloadContent() }
        reloadContent()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // A click in another app doesn't take key status from a non-activating panel, so watch
        // for clicks outside OTAKU and treat them as leaving the field. (Mouse-only global
        // monitors need no Accessibility permission.)
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedOutside() }
        }
    }

    private var outsideClickMonitor: Any?

    private func clickedOutside() {
        holdOpen = false
        endEditing()
        if isExpanded && !isMouseInside { scheduleCollapse() }
    }

    private func build() {
        panel.delegate = self
        root.frame = NSRect(x: 0, y: 0, width: Style.headSize, height: Style.headSize)
        root.autoresizingMask = [.width, .height]
        panel.contentView = root

        dragger.window = panel
        dragger.onBegan = { [weak self] in
            self?.hoverTimer.cancel()
            self?.collapseTimer.cancel()
        }
        dragger.onEnded = { [weak self] in self?.dragEnded() }

        head.dragger = dragger
        head.onMouseDown = { [weak self] in self?.hoverTimer.cancel() }
        head.onClick = { [weak self] in
            guard let self, !self.isExpanded else { return }
            self.expand()
        }
        header.dragger = dragger

        scrollView.documentView = content
        let clip = scrollView.contentView
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            content.topAnchor.constraint(equalTo: clip.topAnchor),
        ])

        content.addCategoryRow.onBegin = { [weak self] in self?.startNewCategory() }
        content.addCategoryRow.onEnd = { [weak self] name in self?.finishNewCategory(name) }

        root.addSubview(background)
        root.addSubview(header)
        root.addSubview(scrollView)
        root.addSubview(head)
        root.onEnter = { [weak self] in self?.pointerEntered() }
        root.onExit = { [weak self] in self?.pointerExited() }
        root.onMouseDown = { [weak self] in self?.endEditing() }   // click on blank card area

        applyLayout()
    }

    // MARK: Public

    func showWindow() {
        panel.orderFrontRegardless()
    }

    /// "Show To-do": open the card and keep it open until the pointer has visited it
    /// or focus moves elsewhere.
    func showCard() {
        panel.orderFrontRegardless()
        expand()
        holdOpen = true
        panel.makeKey()
    }

    /// Opens Change Character (button in the card header).
    var onChangeCharacter: (() -> Void)? {
        get { header.onChangeCharacter }
        set { header.onChangeCharacter = newValue }
    }

    /// Right-click menu for the head and the card header.
    func setContextMenu(_ menu: NSMenu) {
        head.menu = menu
        header.menu = menu
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(menuBegan), name: NSMenu.didBeginTrackingNotification, object: menu)
        nc.addObserver(self, selector: #selector(menuEnded), name: NSMenu.didEndTrackingNotification, object: menu)
    }

    private var isMenuOpen = false
    @objc private func menuBegan() { isMenuOpen = true }
    @objc private func menuEnded() {
        isMenuOpen = false
        if isExpanded && !isMouseInside { scheduleCollapse() }
    }

    func setCharacter(_ image: CGImage?) {
        head.image = image
    }

    var headImage: CGImage? { head.image }

    func endEditing() {
        if isEditingText { panel.makeFirstResponder(nil) }
    }

    func savePosition() {
        defaults.set(Double(anchor.x), forKey: Self.anchorXKey)
        defaults.set(Double(anchor.y), forKey: Self.anchorYKey)
    }

    // MARK: Expand / collapse

    func expand() {
        guard !isExpanded else { return }
        hoverTimer.cancel()
        isExpanded = true
        reloadContent()
        updateExpandedFrame(force: true)
        panel.hasShadow = true
        panel.invalidateShadow()
    }

    func collapse() {
        guard isExpanded else { return }
        endEditing()
        collapseTimer.cancel()
        isExpanded = false
        holdOpen = false
        panel.setFrame(NSRect(origin: anchor, size: NSSize(width: Style.headSize, height: Style.headSize)),
                       display: true)
        applyLayout()
        panel.hasShadow = false
        panel.invalidateShadow()
    }

    private var isMouseInside: Bool {
        NSMouseInRect(NSEvent.mouseLocation, panel.frame, false)
    }

    var isEditingText: Bool {
        (panel.firstResponder as? NSTextView)?.isFieldEditor == true
    }

    private func pointerEntered() {
        if isExpanded {
            collapseTimer.cancel()
            holdOpen = false
        } else {
            hoverTimer.schedule(after: Style.hoverDelay) { [weak self] in
                guard let self, self.isMouseInside, !self.dragger.isDragging else { return }
                self.expand()
            }
        }
    }

    private func pointerExited() {
        if isExpanded {
            scheduleCollapse()
        } else {
            hoverTimer.cancel()
        }
    }

    private func scheduleCollapse() {
        collapseTimer.schedule(after: Style.collapseDelay) { [weak self] in self?.attemptCollapse() }
    }

    private func attemptCollapse() {
        guard isExpanded else { return }
        if isMouseInside || isEditingText || holdOpen || dragger.isDragging || isMenuOpen || isShowingAlert { return }
        collapse()
    }

    // MARK: Geometry

    private func screen(containing rect: NSRect) -> NSScreen? {
        let center = NSPoint(x: rect.midX, y: rect.midY)
        return NSScreen.screens.first { $0.frame.contains(center) }
            ?? NSScreen.screens.max { $0.frame.intersection(rect).area < $1.frame.intersection(rect).area }
            ?? NSScreen.main
    }

    private var headRect: NSRect {
        NSRect(origin: anchor, size: NSSize(width: Style.headSize, height: Style.headSize))
    }

    /// Desired card height: header + task content + two lines of breathing room.
    /// The hidden add-category row sits in the breathing room, so it only adds what doesn't fit.
    var desiredCardHeight: CGFloat {
        let addRow = SectionView.headerHeight + CardContentView.addRowSpacing
        return Style.headSize + content.contentHeight + max(Style.lineHeight, Style.breathingRoom - addRow)
    }

    func expandedFrame() -> (frame: NSRect, headOnRight: Bool) {
        let head = headRect
        let width = Style.cardWidth
        guard let vf = screen(containing: head)?.visibleFrame else {
            return (NSRect(x: head.minX, y: head.maxY - desiredCardHeight, width: width, height: desiredCardHeight), false)
        }
        let height = min(desiredCardHeight, vf.height)
        let onRight = head.minX + width > vf.maxX && head.maxX - width >= vf.minX - 1
        var x = onRight ? head.maxX - width : head.minX
        x = min(max(x, vf.minX), vf.maxX - width)
        var top = min(head.maxY, vf.maxY)
        if top - height < vf.minY { top = vf.minY + height }
        return (NSRect(x: x, y: top - height, width: width, height: height).integral, onRight)
    }

    private func updateExpandedFrame(force: Bool = false) {
        guard isExpanded else { return }
        let (frame, onRight) = expandedFrame()
        headOnRight = onRight
        if force || frame != panel.frame {
            panel.setFrame(frame, display: true)
        }
        applyLayout()
        panel.invalidateShadow()
    }

    private func applyLayout() {
        let bounds = root.bounds
        if !isExpanded {
            background.isHidden = true
            header.isHidden = true
            scrollView.isHidden = true
            head.frame = NSRect(x: 0, y: 0, width: Style.headSize, height: Style.headSize)
            return
        }
        background.isHidden = false
        header.isHidden = false
        scrollView.isHidden = false
        background.frame = bounds
        header.frame = NSRect(x: 0, y: 0, width: bounds.width, height: Style.headSize)
        header.layoutLabels(headOnRight: headOnRight)
        head.frame = NSRect(x: headOnRight ? bounds.width - Style.headSize : 0, y: 0,
                            width: Style.headSize, height: Style.headSize)
        scrollView.frame = NSRect(x: 0, y: Style.headSize, width: bounds.width,
                                  height: max(0, bounds.height - Style.headSize))
        scrollView.verticalScrollElasticity = content.contentHeight > scrollView.frame.height ? .allowed : .none
    }

    // MARK: Position

    private func restorePosition() {
        if defaults.object(forKey: Self.anchorXKey) != nil {
            anchor = NSPoint(x: defaults.double(forKey: Self.anchorXKey), y: defaults.double(forKey: Self.anchorYKey))
        }
        if !isOnScreen(headRect) { anchor = defaultAnchor() }
        panel.setFrame(headRect, display: false)
    }

    private func isOnScreen(_ rect: NSRect) -> Bool {
        NSScreen.screens.contains { screen in
            let overlap = screen.visibleFrame.intersection(rect)
            return overlap.width >= 30 && overlap.height >= 30
        }
    }

    private func defaultAnchor() -> NSPoint {
        guard let vf = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return NSPoint(x: 100, y: 100) }
        return NSPoint(x: vf.maxX - Style.headSize - 24, y: vf.maxY - Style.headSize - 24)
    }

    private func dragEnded() {
        if isExpanded {
            let headInWindow = head.convert(head.bounds, to: nil)
            anchor = panel.convertToScreen(headInWindow).origin
            updateExpandedFrame()
        } else {
            anchor = panel.frame.origin
        }
        if !isOnScreen(headRect) {
            anchor = defaultAnchor()
            if isExpanded { updateExpandedFrame() } else { panel.setFrameOrigin(anchor) }
        }
        savePosition()
        if isExpanded && !isMouseInside { scheduleCollapse() }
    }

    @objc private func screensChanged() {
        if !isOnScreen(headRect) {
            anchor = defaultAnchor()
            savePosition()
        }
        if isExpanded { updateExpandedFrame(force: true) } else { panel.setFrame(headRect, display: true) }
    }

    // MARK: Content

    private func reloadContent() {
        content.reload(categories: store.list.categories)
        for section in content.sections {
            section.update(with: store.list.tasks(in: section.categoryID))
        }
        let open = store.list.openCount, done = store.list.doneCount
        header.summaryLabel.stringValue = open + done == 0
            ? "Nothing to do"
            : "\(open) open · \(done) done"
        updateExpandedFrame()
    }

    private func activateForEditing() {
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    func startDraft(in section: SectionView) {
        if !isExpanded { expand() }
        if let draft = section.draftRow {
            activateForEditing()
            draft.beginEditing()
            return
        }
        endEditing()
        let row = section.showDraft()
        updateExpandedFrame()
        activateForEditing()
        row.beginEditing()
        scrollToVisible(row)
    }

    private func scrollToVisible(_ row: NSView) {
        content.layoutSubtreeIfNeeded()
        let rect = row.convert(row.bounds, to: content)
        content.scrollToVisible(rect.insetBy(dx: 0, dy: -Style.lineHeight))
    }

    // MARK: TaskRowDelegate

    func rowDidRequestEdit(_ row: TaskRowView) {
        guard !row.isEditing else { return }
        endEditing()
        activateForEditing()
        row.beginEditing()
    }

    func row(_ row: TaskRowView, didChangeText text: String) {
        if let id = row.taskID {
            store.mutate { $0.updateText(id, to: text) }   // saved while typing
        }
        updateExpandedFrame()
    }

    func rowDidEndEditing(_ row: TaskRowView, text: String) {
        // Finish after the field editor has fully detached.
        DispatchQueue.main.async { [weak self, weak row] in
            MainActor.assumeIsolated {
                guard let self, let row else { return }
                if row.isDraft {
                    self.content.section(for: row.categoryID)?.removeDraft(row)
                    let added = self.store.mutate { $0.add(text, to: row.categoryID) }
                    if added == nil { self.reloadContent() }
                } else if let id = row.taskID {
                    self.store.mutate { list -> TaskList.FinishResult in
                        list.updateText(id, to: text)
                        return list.finishEditing(id)
                    }
                    self.reloadContent()
                }
                if !self.isEditingText && !self.isMouseInside { self.scheduleCollapse() }
            }
        }
    }

    func rowDidToggle(_ row: TaskRowView) {
        guard let id = row.taskID else { return }
        endEditing()
        store.mutate { $0.toggle(id) }
    }

    func rowDidDelete(_ row: TaskRowView) {
        guard let id = row.taskID else { return }
        endEditing()
        store.mutate { $0.delete(id) }
    }

    // MARK: SectionDelegate (categories)

    func sectionDidRequestAdd(_ section: SectionView) {
        startDraft(in: section)
    }

    func sectionDidRequestRename(_ section: SectionView) {
        guard !section.isRenaming else { return }
        endEditing()
        activateForEditing()
        section.beginRename()
    }

    func section(_ section: SectionView, didChangeName name: String) {
        store.mutate { $0.renameCategory(section.categoryID, to: name) }   // saved while typing
    }

    func sectionDidEndRename(_ section: SectionView, name: String, original: String) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let id = section.categoryID
                self.store.mutate { list in
                    list.renameCategory(id, to: name)
                    list.finishRenaming(id, fallback: original)   // an empty name puts the old one back
                }
                self.reloadContent()
                if !self.isEditingText && !self.isMouseInside { self.scheduleCollapse() }
            }
        }
    }

    func sectionDidRequestDelete(_ section: SectionView) {
        guard let category = store.list.category(section.categoryID) else { return }
        endEditing()
        let count = store.list.tasks(in: category.id).count
        isShowingAlert = true
        let confirmed = confirmCategoryDeletion(category, count)
        isShowingAlert = false
        if confirmed {
            store.mutate { $0.deleteCategory(category.id) }
        }
        panel.orderFrontRegardless()
        if isExpanded && !isMouseInside { scheduleCollapse() }
    }

    private static func askToDeleteCategory(_ category: TaskCategory, taskCount: Int) -> Bool {
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete “\(category.name)”?"
        alert.informativeText = taskCount == 0
            ? "This category has no tasks."
            : "Its \(taskCount) task\(taskCount == 1 ? "" : "s") will be deleted too. This can't be undone."
        let delete = alert.addButton(withTitle: "Delete")
        delete.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func startNewCategory() {
        if !isExpanded { expand() }
        endEditing()
        activateForEditing()
        content.addCategoryRow.beginEditing()
        scrollToVisible(content.addCategoryRow)
    }

    private func finishNewCategory(_ name: String) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.store.mutate({ $0.addCategory(name) }) == nil { self.reloadContent() }
                if !self.isEditingText && !self.isMouseInside { self.scheduleCollapse() }
            }
        }
    }

    // MARK: NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        endEditing()
        holdOpen = false
        if isExpanded && !isMouseInside { scheduleCollapse() }
    }

    // MARK: Testing / snapshots

    var contentForSnapshot: NSView { root }
    func section(named name: String) -> SectionView? {
        store.list.category(named: name).flatMap { content.section(for: $0.id) }
    }
    var addCategoryRowForTesting: AddCategoryRow { content.addCategoryRow }
}

private extension NSRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
