import AppKit

/// Small pill-shaped panel that floats near the mouse cursor showing dictation status.
@MainActor
final class CursorHUD {

    private var panel: NSPanel?
    private let label: NSTextField

    init() {
        label = NSTextField(labelWithString: "")
        label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        label.textColor = .labelColor
        label.translatesAutoresizingMaskIntoConstraints = false
    }

    func show(status: String) {
        label.stringValue = status
        label.sizeToFit()

        let padding: CGFloat = 16
        let height: CGFloat = 28
        let width = max(label.frame.width + padding * 2, 80)

        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.ignoresMouseEvents = true

            let fx = NSVisualEffectView()
            fx.material = .hudWindow
            fx.blendingMode = .behindWindow
            fx.state = .active
            fx.wantsLayer = true
            fx.layer?.cornerRadius = height / 2
            fx.layer?.masksToBounds = true

            fx.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: fx.centerXAnchor),
                label.centerYAnchor.constraint(equalTo: fx.centerYAnchor),
            ])

            p.contentView = fx
            panel = p
        }

        // Resize and reposition above cursor
        var f = panel!.frame
        f.size = NSSize(width: width, height: height)
        panel!.setFrame(f, display: false)
        positionAboveCursor()

        if !panel!.isVisible {
            panel!.orderFront(nil)
        } else {
            panel!.display()
        }
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }

    private func positionAboveCursor() {
        guard let panel else { return }
        let cursor = NSEvent.mouseLocation
        let x = cursor.x - panel.frame.width / 2
        let y = cursor.y + 24
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}
