import AppKit

/// Floating, borderless panel that houses DictationViewController.
/// The glass look is provided by an NSVisualEffectView baked into
/// DictationViewController's own view hierarchy — this keeps the
/// NSWindow/NSPanel contentView ownership simple and crash-free.
final class DictationPanel: NSPanel {

    static let panelWidth: CGFloat = 620
    static let panelMinHeight: CGFloat = 80
    private static let cornerRadius: CGFloat = 18

    init(contentViewController vc: NSViewController) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: Self.panelMinHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        configure(vc: vc)
    }

    // MARK: - Configuration

    private func configure(vc: NSViewController) {
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        // Set the VC normally — its view already contains the NSVisualEffectView background.
        self.contentViewController = vc

        // Round the window's own layer so the shadow clips nicely.
        contentView?.wantsLayer = true
        contentView?.layer?.cornerRadius = Self.cornerRadius
        contentView?.layer?.masksToBounds = true
    }

    // MARK: - Positioning

    /// Position the panel centered horizontally, just above the cursor.
    func positionNearCursor() {
        let cursor = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(cursor, $0.frame, false) })
                    ?? NSScreen.main ?? NSScreen.screens[0]

        let x = min(
            max(cursor.x - Self.panelWidth / 2, screen.visibleFrame.minX + 8),
            screen.visibleFrame.maxX - Self.panelWidth - 8
        )
        let y = min(cursor.y + 40, screen.visibleFrame.maxY - Self.panelMinHeight - 8)

        setFrameOrigin(NSPoint(x: x, y: y))
    }

    // MARK: - Resize to fit content

    func resizeToFit(contentHeight: CGFloat) {
        let h = max(contentHeight, Self.panelMinHeight)
        var f = frame
        let delta = h - f.height
        f.origin.y -= delta   // grow upward
        f.size.height = h
        setFrame(f, display: true, animate: false)
    }

    // MARK: - Key handling

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
