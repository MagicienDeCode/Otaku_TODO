import AppKit
import ServiceManagement

/// The ✓ menu bar item.
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    /// Also used as the right-click menu on the widget's head and card header.
    let menu = NSMenu()
    private let loginItem = NSMenuItem(title: "Launch at Login", action: nil, keyEquivalent: "")

    var onShowTodo: (() -> Void)?
    var onChangeCharacter: (() -> Void)?

    override init() {
        super.init()
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "OTAKU To-do")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "OTAKU To-do"
        }
        menu.delegate = self
        menu.autoenablesItems = false

        add("Show To-do", #selector(showTodo))
        add("Change Character…", #selector(changeCharacter), key: ",")
        menu.addItem(.separator())
        loginItem.target = self
        loginItem.action = #selector(toggleLogin)
        menu.addItem(loginItem)
        add("Login Item Settings…", #selector(openLoginSettings))
        menu.addItem(.separator())
        add("Quit OTAKU", #selector(quit), key: "q")

        statusItem.menu = menu
    }

    private func add(_ title: String, _ action: Selector, key: String = "") {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        switch LoginItem.status {
        case .enabled:
            loginItem.state = .on
            loginItem.title = "Launch at Login"
        case .requiresApproval:
            loginItem.state = .mixed
            loginItem.title = "Launch at Login (needs approval)"
        default:
            loginItem.state = .off
            loginItem.title = "Launch at Login"
        }
    }

    @objc private func showTodo() { onShowTodo?() }
    @objc private func changeCharacter() { onChangeCharacter?() }
    @objc private func toggleLogin() { LoginItem.toggle() }
    @objc private func openLoginSettings() { LoginItem.openSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
}
