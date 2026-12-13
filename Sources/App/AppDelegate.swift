import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var paths = AppPaths.standard()
    private(set) var store: TaskStore!
    private(set) var library: CharacterLibrary!
    private(set) var widget: WidgetController!
    private var statusMenu: StatusMenuController?
    private var settings: CharacterSettingsController?
    private var terminationSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        handleTerminationSignal()
        try? FileManager.default.createDirectory(at: paths.dataDirectory, withIntermediateDirectories: true)
        store = TaskStore(fileURL: paths.tasksFile)
        library = CharacterLibrary(paths: paths,
                                   bundledDefaultURL: Bundle.main.url(forResource: "hachiware", withExtension: "png"))

        installMainMenu()

        widget = WidgetController(store: store)
        widget.setCharacter(library.currentImage())
        widget.showWindow()

        let menu = StatusMenuController()
        menu.onShowTodo = { [weak self] in self?.widget.showCard() }
        menu.onChangeCharacter = { [weak self] in self?.showCharacterSettings() }
        widget.onChangeCharacter = { [weak self] in self?.showCharacterSettings() }
        widget.setContextMenu(menu.menu)
        statusMenu = menu

        if !paths.problems.isEmpty { warnAboutConfig(paths) }
        if let backup = store.corruptBackupURL { warnAboutCorruptFile(backup) }

        if ProcessInfo.processInfo.environment["OTAKU_SKIP_LOGIN_ITEM"] == nil {
            LoginItem.requestOnFirstRun()
        }
    }

    /// `kill`/`pkill` (used by start.sh --stop and install.sh) quits like the Quit menu item,
    /// so pending changes are flushed and the position is saved.
    private func handleTerminationSignal() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated { NSApp.terminate(nil) }
        }
        source.resume()
        terminationSignal = source
    }

    func applicationWillTerminate(_ notification: Notification) {
        widget?.endEditing()
        widget?.savePosition()
        store?.flush()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    @objc func showCharacterSettings() {
        if settings == nil {
            let controller = CharacterSettingsController(library: library)
            controller.onApply = { [weak self] image in self?.widget.setCharacter(image) }
            settings = controller
        }
        settings?.show()
    }

    @objc func showTodo() { widget.showCard() }

    private func warnAboutConfig(_ paths: AppPaths) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "There's a problem with conf.yaml"
        alert.informativeText = paths.problems.joined(separator: "\n\n")
            + "\n\nOTAKU is using:\nData: \(paths.dataDirectory.path)\nPictures: \(paths.publicDirectory.path)"
        alert.addButton(withTitle: "OK")
        if let file = paths.configFile {
            alert.addButton(withTitle: "Show conf.yaml")
            if alert.runModal() == .alertSecondButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([file])
            }
        } else {
            alert.runModal()
        }
    }

    private func warnAboutCorruptFile(_ backup: URL) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Your task file couldn't be read"
        alert.informativeText = "OTAKU started with an empty list. The unreadable file was kept as \(backup.lastPathComponent) in \(backup.deletingLastPathComponent().path)."
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Show in Finder")
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting([backup])
        }
    }

    /// The menu bar isn't visible for an accessory app, but its shortcuts (⌘, ⌘Q, editing keys)
    /// still work while OTAKU is active, e.g. in the Change Character window.
    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "OTAKU")
        appMenu.addItem(withTitle: "Show To-do", action: #selector(showTodo), keyEquivalent: "")
        appMenu.addItem(withTitle: "Change Character…", action: #selector(showCharacterSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit OTAKU", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        for item in appMenu.items where item.action == #selector(showTodo) || item.action == #selector(showCharacterSettings) {
            item.target = self
        }
        NSApp.mainMenu = main
    }
}
