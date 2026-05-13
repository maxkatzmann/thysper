import AppKit
import Carbon.HIToolbox
import os

// MARK: - HotkeyKey

enum HotkeyKey: String, CaseIterable {
    case globe        = "globe"
    case rightCommand = "rightCommand"

    /// Short human-readable label (used in menus and hint labels).
    var menuLabel: String {
        switch self {
        case .globe:        return "Globe"
        case .rightCommand: return "Right Command"
        }
    }

    /// SF Symbol name for this key.
    var sfSymbolName: String {
        switch self {
        case .globe:        return "globe"
        case .rightCommand: return "command"
        }
    }

    var displayName: String { menuLabel }

    /// CGEventType.flagsChanged keyCode for this key.
    var keyCode: Int64 {
        switch self {
        case .globe:        return 63  // kVK_Function
        case .rightCommand: return 54  // kVK_RightCommand
        }
    }

    /// The CGEventFlags bit that indicates this key is held down.
    var downFlag: CGEventFlags {
        switch self {
        case .globe:        return .maskSecondaryFn
        case .rightCommand: return .maskCommand
        }
    }

    static var stored: HotkeyKey {
        HotkeyKey(rawValue: UserDefaults.standard.string(forKey: "hotkeyKey") ?? "") ?? .globe
    }
}

// MARK: - Delegate

@MainActor
protocol HotkeyManagerDelegate: AnyObject {
    func hotkeyTriggered()
}

// MARK: - HotkeyManager

/// Listens for the global hotkey (Globe/Fn tap by default) via CGEventTap.
///
/// Requires Accessibility permission (`AXIsProcessTrusted`).
/// A tap is defined as press+release within `tapThreshold` seconds.
///
/// If the event tap cannot be created at init time (accessibility not yet
/// granted), it retries automatically when the system posts the
/// `com.apple.accessibility.api` distributed notification.
final class HotkeyManager: @unchecked Sendable {

    weak var delegate: HotkeyManagerDelegate?

    // Globe/Fn key detection
    private var pressTime: Date?
    private let tapThreshold: TimeInterval = 0.35

    // CGEventTap plumbing
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private let log = Logger(subsystem: "com.thysper", category: "HotkeyManager")

    // Notification observer token
    private var axObserver: Any?

    init() {
        startTapIfPossible()
        observeAccessibilityChanges()
    }

    deinit {
        stopTap()
        if let obs = axObserver {
            DistributedNotificationCenter.default().removeObserver(obs)
        }
    }

    // MARK: - Public

    /// Check (and request) Accessibility permission. Returns true if granted.
    @MainActor
    static func requestAccessibilityIfNeeded() -> Bool {
        let trusted = AXIsProcessTrusted()
        if !trusted {
            let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            AXIsProcessTrustedWithOptions(opts)
        }
        return trusted
    }

    /// Retry creating the event tap (call after granting Accessibility permission).
    func retryIfNeeded() {
        guard eventTap == nil else {
            log.debug("retryIfNeeded: tap already active")
            return
        }
        guard AXIsProcessTrusted() else {
            log.warning("retryIfNeeded: Accessibility still not granted")
            return
        }
        log.info("retryIfNeeded: Accessibility now granted — creating event tap")
        startTapIfPossible()
    }

    // MARK: - Private

    private func startTapIfPossible() {
        guard AXIsProcessTrusted() else {
            log.warning("startTap: Accessibility NOT granted — event tap skipped. Grant in System Settings → Privacy & Security → Accessibility, then relaunch or wait.")
            return
        }

        // Store self in the global so the C callback can reach us.
        HotkeyManager._instance = self

        let mask: CGEventMask = (1 << CGEventType.flagsChanged.rawValue)
        eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: globeEventCallback,
            userInfo: nil
        )

        guard let tap = eventTap else {
            log.error("startTap: CGEvent.tapCreate returned nil even though AXIsProcessTrusted()==true. Try relaunching the app.")
            return
        }

        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        log.info("startTap: CGEventTap created and enabled ✓ — Globe key is active")
    }

    private func stopTap() {
        if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let src = runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes) }
        eventTap = nil
        runLoopSource = nil
        HotkeyManager._instance = nil
    }

    /// macOS posts `com.apple.accessibility.api` on the distributed notification center
    /// whenever accessibility permissions change — use this to auto-retry tap creation.
    private func observeAccessibilityChanges() {
        axObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Small delay — the permission database may not be updated yet.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self?.retryIfNeeded()
            }
        }
    }

    fileprivate func receiveFlagsChanged(keyCode: Int64, flags: CGEventFlags) {
        log.debug("flagsChanged: keyCode=\(keyCode) flags=0x\(String(flags.rawValue, radix: 16))")

        let key = HotkeyKey.stored
        guard keyCode == key.keyCode else { return }

        let isDown = flags.contains(key.downFlag)

        if isDown {
            if pressTime == nil { pressTime = Date() }
        } else {
            guard let t = pressTime else { return }
            pressTime = nil
            let elapsed = Date().timeIntervalSince(t)
            log.debug("\(key.displayName) released after \(String(format: "%.3f", elapsed))s (threshold \(self.tapThreshold)s)")
            if elapsed < tapThreshold {
                log.info("\(key.displayName) tap detected → triggering hotkey")
                Task { @MainActor [weak self] in self?.delegate?.hotkeyTriggered() }
            }
        }
    }

    // Global slot — only one HotkeyManager exists at a time.
    nonisolated(unsafe) static var _instance: HotkeyManager?
}

// MARK: - C Callback (must be a free function)

private func globeEventCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if type == .flagsChanged {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags
        HotkeyManager._instance?.receiveFlagsChanged(keyCode: keyCode, flags: flags)
    }
    return Unmanaged.passRetained(event)
}
