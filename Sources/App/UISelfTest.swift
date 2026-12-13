import AppKit

/// `OTAKU --ui-selftest`: drives the real widget (panel, field editor, rows) through the
/// editing flow with a temporary data folder, then exits 0 on success.
/// It briefly shows the widget on screen, so build.sh runs it only with `--ui-test`.
@MainActor
enum UISelfTest {
    private static var failures = 0

    private static func check(_ ok: Bool, _ message: String) {
        if ok { print("  ✓ \(message)") } else { failures += 1; print("  ✗ \(message)") }
    }

    private static func pump(_ seconds: TimeInterval = 0.05) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private static func editor(_ widget: WidgetController) -> NSTextView? {
        widget.panel.firstResponder as? NSTextView
    }

    static func run() -> Int32 {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("otaku-uitest-\(UUID().uuidString)")
        try? fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        let suite = "otaku-uitest-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        NSApp.finishLaunching()
        let file = temp.appendingPathComponent("tasks.json")
        let store = TaskStore(fileURL: file, debounceInterval: 0.1)
        let widget = WidgetController(store: store, defaults: defaults)
        widget.showWindow()
        widget.expand()
        pump()
        check(widget.isExpanded && widget.panel.frame.width == Style.cardWidth, "card expands to 300 pt wide")
        let emptyHeight = widget.panel.frame.height

        // New task: type, press Return.
        let workID = store.list.category(named: "Work")!.id
        let prID = store.list.category(named: "PR")!.id
        let alertID = store.list.category(named: "Alert")!.id
        let work = widget.section(named: "Work")!
        widget.startDraft(in: work)
        pump()
        check(work.draftRow?.isEditing == true && editor(widget) != nil, "+ opens a focused draft row")
        editor(widget)?.insertText("Write report", replacementRange: NSRange(location: NSNotFound, length: 0))
        check(store.list.items.isEmpty, "draft is not saved while typing")
        editor(widget)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        pump()
        check(store.list.tasks(in: workID).map(\.text) == ["Write report"], "Return saves the draft")
        check(work.draftRow == nil && !widget.isEditingText, "draft row closes after saving")
        check(widget.panel.frame.height > emptyHeight, "card grows with content")

        // Empty draft: nothing saved, no row left behind.
        widget.startDraft(in: work)
        pump()
        editor(widget)?.insertText("   ", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor(widget)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        pump()
        check(store.list.items.count == 1 && work.draftRow == nil, "empty draft is discarded")

        // Leaving the field saves non-empty text.
        let pr = widget.section(named: "PR")!
        widget.startDraft(in: pr)
        pump()
        editor(widget)?.insertText("Review #12", replacementRange: NSRange(location: NSNotFound, length: 0))
        widget.startDraft(in: widget.section(named: "Alert")!)   // focus moves elsewhere
        pump()
        check(store.list.tasks(in: prID).map(\.text) == ["Review #12"], "leaving a draft saves it")
        check(widget.section(named: "Alert")?.draftRow?.isEditing == true, "new draft takes focus")
        widget.endEditing()
        pump()

        // Edit an existing task: saves while typing, Escape finishes.
        guard let task = store.list.tasks(in: workID).first, let row = work.row(for: task.id) else {
            check(false, "task row exists"); return 1
        }
        widget.rowDidRequestEdit(row)
        pump()
        check(row.isEditing, "clicking a task opens its edit field")
        editor(widget)?.insertText(" today", replacementRange: NSRange(location: NSNotFound, length: 0))
        check(store.list.task(task.id)?.text == "Write report today", "edits save while typing")
        check(store.hasPendingChanges, "save is scheduled")
        editor(widget)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        pump()
        check(!row.isEditing && store.list.task(task.id)?.text == "Write report today", "Escape finishes editing")

        // Clearing the text deletes the task when editing ends.
        widget.rowDidRequestEdit(row)
        pump()
        editor(widget)?.selectAll(nil)
        editor(widget)?.deleteBackward(nil)
        check(store.list.task(task.id) != nil, "cleared task stays while still editing")
        editor(widget)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        pump()
        check(store.list.task(task.id) == nil && work.row(for: task.id) == nil, "cleared task is deleted on finish")

        // Toggle and ordering.
        store.mutate { list in
            list.add("A", to: alertID); list.add("B", to: alertID); list.add("C", to: alertID)
        }
        pump()
        let alert = widget.section(named: "Alert")!
        let ids = store.list.tasks(in: alertID).map(\.id)
        if let first = alert.row(for: ids[0]) { widget.rowDidToggle(first) }
        pump()
        let order = alert.allRows.compactMap { $0.taskID }.compactMap { store.list.task($0)?.text }
        check(order == ["B", "C", "A"], "completed task moves to the bottom (\(order))")
        if let a = alert.row(for: ids[0]) { widget.rowDidToggle(a) }
        pump()
        let restored = alert.allRows.compactMap { $0.taskID }.compactMap { store.list.task($0)?.text }
        check(restored == ["A", "B", "C"], "restored task moves back up (\(restored))")

        // Delete.
        if let b = alert.row(for: ids[1]) { widget.rowDidDelete(b) }
        pump()
        check(store.list.task(ids[1]) == nil && alert.row(for: ids[1]) == nil, "× deletes the task")

        // Rename a category: live save, Return finishes; clearing the name puts the old one back.
        widget.sectionDidRequestRename(pr)
        pump()
        check(pr.isRenaming, "clicking a heading opens its name field")
        editor(widget)?.insertText("Reviews", replacementRange: editor(widget)?.selectedRange() ?? NSRange(location: 0, length: 0))
        check(store.list.category(prID)?.name == "Reviews", "rename saves while typing")
        editor(widget)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        pump()
        check(!pr.isRenaming && store.list.category(prID)?.name == "Reviews", "Return finishes renaming")
        widget.sectionDidRequestRename(pr)
        pump()
        editor(widget)?.selectAll(nil)
        editor(widget)?.deleteBackward(nil)
        editor(widget)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        pump()
        check(store.list.category(prID)?.name == "Reviews", "empty name reverts instead of deleting")

        // Add a category from the hidden row at the end.
        let before = store.list.categories.count
        widget.startNewCategory()
        pump()
        check(widget.addCategoryRowForTesting.isEditing, "the add row opens a name field")
        editor(widget)?.insertText("Home", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor(widget)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        pump()
        check(store.list.categories.map(\.name).last == "Home" && store.list.categories.count == before + 1,
              "new category added at the end (\(store.list.categories.map(\.name)))")
        check(widget.section(named: "Home") != nil, "new category shows a section")
        widget.startNewCategory()
        pump()
        editor(widget)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        pump()
        check(store.list.categories.count == before + 1, "empty new category is discarded")

        // Deleting asks first; Cancel keeps everything.
        var asked: (String, Int)?
        widget.confirmCategoryDeletion = { category, count in asked = (category.name, count); return false }
        let alertTasks = store.list.tasks(in: alertID).count
        widget.sectionDidRequestDelete(alert)
        pump()
        check(asked?.0 == "Alert" && asked?.1 == alertTasks, "confirmation shows the name and task count")
        check(store.list.category(alertID) != nil, "Cancel keeps the category")
        widget.confirmCategoryDeletion = { _, _ in true }
        widget.sectionDidRequestDelete(alert)
        pump()
        check(store.list.category(alertID) == nil && store.list.tasks(in: alertID).isEmpty, "Delete removes it and its tasks")
        check(widget.section(named: "Alert") == nil, "its section disappears")

        // Height = header + content + two lines; scrolls only at the screen limit.
        let expected = min(widget.desiredCardHeight, widget.panel.screen?.visibleFrame.height ?? .greatestFiniteMagnitude)
        check(abs(widget.panel.frame.height - expected) < 1.5, "card height fits content plus two lines")
        for i in 0..<60 { store.mutate { $0.add("Overflow task \(i)", to: workID) } }
        pump()
        let screenHeight = widget.panel.screen?.visibleFrame.height ?? 0
        check(widget.panel.frame.height <= screenHeight + 0.5, "card never exceeds the screen height")
        check(widget.panel.frame.minY >= (widget.panel.screen?.visibleFrame.minY ?? 0) - 0.5, "card stays on screen")

        // Collapse returns to the 74 pt head at the remembered spot.
        widget.collapse()
        pump()
        check(widget.panel.frame.size == NSSize(width: Style.headSize, height: Style.headSize), "collapses to 74×74")

        // Quit flushes.
        store.flush()
        let saved = TaskStore(fileURL: file)
        check(saved.list.items.count == store.list.items.count, "flush writes everything to disk")

        widget.panel.orderOut(nil)
        print(failures == 0 ? "UI self-test passed" : "UI self-test FAILED (\(failures))")
        return failures == 0 ? 0 : 1
    }
}
