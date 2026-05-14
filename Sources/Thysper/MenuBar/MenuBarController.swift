import AppKit

/// Owns the NSStatusItem and the menu bar menu for Thysper.
@MainActor
final class MenuBarController {

    private let statusItem: NSStatusItem
    private weak var settingsWindowController: SettingsWindowController?
    private weak var dictationCoordinator: DictationCoordinator?

    init(settingsWindowController: SettingsWindowController,
         dictationCoordinator: DictationCoordinator) {
        self.settingsWindowController = settingsWindowController
        self.dictationCoordinator = dictationCoordinator
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        configure()
    }

    private func configure() {
        if let button = statusItem.button {
            button.image = NSImage(
                systemSymbolName: "waveform.and.mic",
                accessibilityDescription: "Thysper"
            )
            button.toolTip = "Thysper — press Globe key to dictate"
        }
        statusItem.menu = buildMenu()
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu(title: "Thysper")

        let dictateItem = NSMenuItem(
            title: "Start Dictating",
            action: #selector(startDictating),
            keyEquivalent: ""
        )
        dictateItem.image = NSImage(
            systemSymbolName: "mic.fill",
            accessibilityDescription: "Start Dictating"
        )
        dictateItem.target = self
        menu.addItem(dictateItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit Thysper",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        menu.addItem(quitItem)

        return menu
    }

    @objc private func startDictating() {
        dictationCoordinator?.handleHotkey()
    }

    @objc private func openSettings() {
        settingsWindowController?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
