import AppKit
import AVFoundation
import ApplicationServices
import Speech

/// Four-tab settings window: Setup · Language · Hotkey · General.
@MainActor
final class SettingsWindowController: NSWindowController {

    private let languageManager: LanguageManager
    private var tabView: NSTabView!

    init(languageManager: LanguageManager) {
        self.languageManager = languageManager
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 360),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Thysper Settings"
        window.center()
        super.init(window: window)
        window.delegate = self
        buildUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Build

    private func buildUI() {
        // Remove old tabView if rebuilding
        tabView?.removeFromSuperview()

        tabView = NSTabView(frame: .zero)
        tabView.translatesAutoresizingMaskIntoConstraints = false
        tabView.tabViewType = .topTabsBezelBorder

        tabView.addTabViewItem(makeItem(label: "Setup",    view: setupTab()))
        tabView.addTabViewItem(makeItem(label: "Language", view: languageTab()))
        tabView.addTabViewItem(makeItem(label: "Hotkey",   view: hotkeyTab()))
        tabView.addTabViewItem(makeItem(label: "General",  view: generalTab()))

        window!.contentView!.addSubview(tabView)
        NSLayoutConstraint.activate([
            tabView.leadingAnchor.constraint(equalTo: window!.contentView!.leadingAnchor, constant: 12),
            tabView.trailingAnchor.constraint(equalTo: window!.contentView!.trailingAnchor, constant: -12),
            tabView.topAnchor.constraint(equalTo: window!.contentView!.topAnchor, constant: 12),
            tabView.bottomAnchor.constraint(equalTo: window!.contentView!.bottomAnchor, constant: -12),
        ])
    }

    /// Refresh just the Setup tab (e.g. after mic permission changes).
    private func refreshSetupTab() {
        guard let item = tabView.tabViewItem(at: 0) as NSTabViewItem? else {
            buildUI(); return
        }
        item.view = setupTab()
    }

    /// Refresh just the Language tab in-place (called after install/remove).
    private func refreshLanguageTab() {
        guard let item = tabView.tabViewItem(at: 1) as NSTabViewItem? else {
            buildUI(); return
        }
        item.view = languageTab()
    }

    private func makeItem(label: String, view: NSView) -> NSTabViewItem {
        let item = NSTabViewItem()
        item.label = label
        item.view = view
        return item
    }

    // MARK: - Tabs

    private func setupTab() -> NSView {
        let v = NSView()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: "Getting Started")
        title.font = NSFont.boldSystemFont(ofSize: 16)

        let micRow = micPermissionRow()
        let axRow  = axPermissionRow()

        stack.addArrangedSubview(title)
        stack.addArrangedSubview(micRow)
        stack.addArrangedSubview(axRow)

        // Rows must fill the stack's full width so their buttons can sit at the trailing edge.
        micRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        axRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        v.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: v.topAnchor, constant: 16),
        ])
        return v
    }

    /// Builds the microphone row with a state-aware button:
    ///  • Not determined → "Enable"  (triggers the system dialog in-place)
    ///  • Authorized      → "✓ Granted" (disabled)
    ///  • Denied/restricted → "Open Settings…"
    private func micPermissionRow() -> NSView {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        let (buttonTitle, action, enabled): (String, Selector, Bool)
        switch status {
        case .authorized:
            (buttonTitle, action, enabled) = ("✓ Granted", #selector(openMicSettings), false)
        case .denied, .restricted:
            (buttonTitle, action, enabled) = ("Open Settings…", #selector(openMicSettings), true)
        default: // .notDetermined
            (buttonTitle, action, enabled) = ("Enable", #selector(requestMicPermission), true)
        }

        let row = NSStackView()
        row.orientation = .horizontal
        row.distribution = .fill
        row.spacing = 8

        let img = NSImageView()
        img.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)
        img.contentTintColor = .secondaryLabelColor
        img.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        let labelStack = NSStackView()
        labelStack.orientation = .vertical
        labelStack.alignment = .leading
        labelStack.spacing = 2
        labelStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let titleLabel = NSTextField(labelWithString: "Microphone")
        titleLabel.font = NSFont.systemFont(ofSize: 13)
        let detailLabel = NSTextField(labelWithString: "Required for audio capture")
        detailLabel.font = NSFont.systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        labelStack.addArrangedSubview(titleLabel)
        labelStack.addArrangedSubview(detailLabel)

        let btn = NSButton(title: buttonTitle, target: self, action: action)
        btn.bezelStyle = .rounded
        btn.isEnabled = enabled
        btn.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        row.addArrangedSubview(img)
        row.addArrangedSubview(labelStack)
        row.addArrangedSubview(btn)
        return row
    }

    /// Accessibility row: "Enable" triggers AXIsProcessTrustedWithOptions (shows system prompt
    /// directing the user to System Settings). Shows "✓ Granted" once trusted.
    private func axPermissionRow() -> NSView {
        let trusted = AXIsProcessTrusted()
        let (buttonTitle, action, enabled): (String, Selector, Bool) = trusted
            ? ("✓ Granted", #selector(openAxSettings), false)
            : ("Enable",    #selector(requestAxPermission), true)

        let row = NSStackView()
        row.orientation = .horizontal
        row.distribution = .fill
        row.spacing = 8

        let img = NSImageView()
        img.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: nil)
        img.contentTintColor = .secondaryLabelColor
        img.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        let labelStack = NSStackView()
        labelStack.orientation = .vertical
        labelStack.alignment = .leading
        labelStack.spacing = 2
        labelStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let titleLabel = NSTextField(labelWithString: "Accessibility")
        titleLabel.font = NSFont.systemFont(ofSize: 13)
        let detailLabel = NSTextField(labelWithString: "Required for global hotkey & paste")
        detailLabel.font = NSFont.systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        labelStack.addArrangedSubview(titleLabel)
        labelStack.addArrangedSubview(detailLabel)

        let btn = NSButton(title: buttonTitle, target: self, action: action)
        btn.bezelStyle = .rounded
        btn.isEnabled = enabled
        btn.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        row.addArrangedSubview(img)
        row.addArrangedSubview(labelStack)
        row.addArrangedSubview(btn)
        return row
    }

    private func languageTab() -> NSView {
        let v = NSView()
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        let header = NSTextField(labelWithString: "On-device Language Models")
        header.font = NSFont.boldSystemFont(ofSize: 13)
        stack.addArrangedSubview(header)

        let note = NSTextField(wrappingLabelWithString:
            "Select a language to use for transcription. Models are managed by the system and shared with other apps.")
        note.font = NSFont.systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(note)

        let allLocales = languageManager.supportedLocales
        if allLocales.isEmpty {
            let empty = NSTextField(labelWithString: "No supported languages found on this device.")
            empty.textColor = .secondaryLabelColor
            empty.font = NSFont.systemFont(ofSize: 12)
            stack.addArrangedSubview(empty)
        } else {
            for locale in allLocales {
                let row = localeRow(locale)
                stack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }

        let clip = NSClipView()
        clip.documentView = stack
        scroll.contentView = clip

        v.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: v.topAnchor, constant: 16),
            scroll.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -16),
            stack.widthAnchor.constraint(equalTo: scroll.widthAnchor),
        ])
        return v
    }

    private func localeRow(_ locale: Locale) -> NSView {
        let isSelected = languageManager.selectedLocale.identifier == locale.identifier
        let isInstalled = languageManager.isAssetInstalled(for: locale)

        let row = NSStackView()
        row.orientation = .horizontal
        row.distribution = .fill
        row.spacing = 8

        let radioBtn = NSButton(radioButtonWithTitle: languageManager.displayName(locale),
                                target: self, action: #selector(localeSelected(_:)))
        radioBtn.state = isSelected ? .on : .off
        radioBtn.identifier = NSUserInterfaceItemIdentifier(locale.identifier)
        radioBtn.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let stateLabel = NSTextField(labelWithString: isInstalled ? "✓" : "")
        stateLabel.textColor = .systemGreen
        stateLabel.font = NSFont.systemFont(ofSize: 13)
        stateLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        let installState = languageManager.installState
        let isInstalling: Bool
        if case .installing(let loc) = installState, loc.identifier == locale.identifier {
            isInstalling = true
        } else {
            isInstalling = false
        }

        let actionBtn: NSButton
        if isInstalled {
            actionBtn = NSButton(title: "Installed", target: nil, action: nil)
            actionBtn.isEnabled = false
        } else if isInstalling {
            actionBtn = NSButton(title: "Installing…", target: nil, action: nil)
            actionBtn.isEnabled = false
        } else {
            actionBtn = NSButton(title: "Install", target: self, action: #selector(installLocale(_:)))
            actionBtn.identifier = NSUserInterfaceItemIdentifier(locale.identifier)
        }
        actionBtn.bezelStyle = .rounded
        actionBtn.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        row.addArrangedSubview(radioBtn)
        row.addArrangedSubview(stateLabel)
        row.addArrangedSubview(actionBtn)
        return row
    }

    private func hotkeyTab() -> NSView {
        let v = NSView()

        let label = NSTextField(labelWithString: "Trigger key")
        label.font = NSFont.systemFont(ofSize: 13)
        label.translatesAutoresizingMaskIntoConstraints = false

        let popup = NSPopUpButton()
        for key in HotkeyKey.allCases {
            popup.addItem(withTitle: key.menuLabel)
            if let img = NSImage(systemSymbolName: key.sfSymbolName, accessibilityDescription: nil) {
                popup.lastItem?.image = img
            }
            popup.lastItem?.representedObject = key
        }
        // Reflect current selection.
        let current = HotkeyKey.stored
        if let idx = HotkeyKey.allCases.firstIndex(of: current) {
            popup.selectItem(at: idx)
        }
        popup.target = self
        popup.action = #selector(hotkeySelectionChanged(_:))
        popup.translatesAutoresizingMaskIntoConstraints = false

        let note = NSTextField(wrappingLabelWithString:
            "A single tap triggers the dictation panel. Hold for longer than 0.35 s to use the key normally.")
        note.font = NSFont.systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.translatesAutoresizingMaskIntoConstraints = false

        v.addSubview(label)
        v.addSubview(popup)
        v.addSubview(note)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 16),
            label.centerYAnchor.constraint(equalTo: popup.centerYAnchor),
            label.topAnchor.constraint(equalTo: v.topAnchor, constant: 16),

            popup.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -16),
            popup.topAnchor.constraint(equalTo: v.topAnchor, constant: 16),

            note.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 16),
            note.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -16),
            note.topAnchor.constraint(equalTo: popup.bottomAnchor, constant: 10),
        ])
        return v
    }

    private func generalTab() -> NSView {
        let v = NSView()
        let label = NSTextField(labelWithString: "Launch at Login")
        label.font = NSFont.systemFont(ofSize: 13)
        label.translatesAutoresizingMaskIntoConstraints = false

        let toggle = NSSwitch()
        toggle.state = UserDefaults.standard.bool(forKey: "launchAtLogin") ? .on : .off
        toggle.target = self
        toggle.action = #selector(toggleLaunchAtLogin(_:))
        toggle.translatesAutoresizingMaskIntoConstraints = false

        v.addSubview(label)
        v.addSubview(toggle)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 16),
            label.centerYAnchor.constraint(equalTo: toggle.centerYAnchor),
            label.topAnchor.constraint(equalTo: v.topAnchor, constant: 16),
            toggle.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -16),
            toggle.topAnchor.constraint(equalTo: v.topAnchor, constant: 16),
        ])
        return v
    }

    // MARK: - Helper views

    private func permissionRow(icon: String, label: String, detail: String, action: Selector) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 8

        let img = NSImageView()
        img.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        img.contentTintColor = .secondaryLabelColor
        img.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        let labelStack = NSStackView()
        labelStack.orientation = .vertical
        labelStack.alignment = .leading
        labelStack.spacing = 2
        let titleLabel = NSTextField(labelWithString: label)
        titleLabel.font = NSFont.systemFont(ofSize: 13)
        let detailLabel = NSTextField(labelWithString: detail)
        detailLabel.font = NSFont.systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        labelStack.addArrangedSubview(titleLabel)
        labelStack.addArrangedSubview(detailLabel)

        let btn = NSButton(title: "Open Settings…", target: self, action: action)
        btn.bezelStyle = .rounded
        btn.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        row.addArrangedSubview(img)
        row.addArrangedSubview(labelStack)
        row.addArrangedSubview(btn)
        return row
    }

    // MARK: - Actions

    @objc private func requestMicPermission() {
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshSetupTab() }
        }
    }

    @objc private func requestAxPermission() {
        // Prompts the system alert that directs the user to System Settings > Accessibility.
        // "AXTrustedCheckOptionPrompt" is the raw key for kAXTrustedCheckOptionPrompt.
        // We use the string literal to avoid Swift 6 strict-concurrency issues with the CF global.
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        AXIsProcessTrustedWithOptions(opts)
        // The row will refresh via windowDidBecomeKey when the user returns to the app.
    }

    @objc private func openMicSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }

    @objc private func openAxSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func localeSelected(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        let locale = Locale(identifier: id)
        languageManager.setLocale(locale)
        refreshLanguageTab()
    }

    @objc private func installLocale(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        let locale = Locale(identifier: id)
        Task {
            try? await languageManager.install(locale: locale)
            refreshLanguageTab()
        }
    }

    @objc private func hotkeySelectionChanged(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? HotkeyKey else { return }
        UserDefaults.standard.set(key.rawValue, forKey: "hotkeyKey")
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSSwitch) {
        UserDefaults.standard.set(sender.state == .on, forKey: "launchAtLogin")
        // ServiceManagement registration would go here for a full implementation
    }
}

// MARK: - NSWindowDelegate

extension SettingsWindowController: NSWindowDelegate {
    /// Refresh the Setup tab whenever the settings window regains focus — the user
    /// may have just come back from granting Accessibility in System Settings.
    func windowDidBecomeKey(_ notification: Notification) {
        refreshSetupTab()
    }
}
