import AppKit
import Carbon.HIToolbox
import os

/// Copies `text` to the clipboard then synthetically posts Cmd+V to paste it
/// into the frontmost app. Preserves and restores the previous clipboard contents.
enum PasteCoordinator {

    private static let log = Logger(subsystem: "com.thysper", category: "PasteCoordinator")

    static func paste(text: String) {
        let pb = NSPasteboard.general
        // Save current clipboard
        let savedContents = pb.pasteboardItems?.compactMap { item -> (types: [NSPasteboard.PasteboardType], data: [(NSPasteboard.PasteboardType, Data)])? in
            let pairs = item.types.compactMap { t in
                item.data(forType: t).map { (t, $0) }
            }
            return pairs.isEmpty ? nil : (types: item.types, data: pairs)
        }

        // Write our text
        pb.clearContents()
        pb.setString(text, forType: .string)

        // Tiny delay so the frontmost app has received focus back from our panel closing
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            postCmdV()
            // Restore after paste has had time to complete
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                restore(pb: pb, saved: savedContents)
            }
        }
    }

    // MARK: - Private

    private static func postCmdV() {
        let src = CGEventSource(stateID: .hidSystemState)

        // Key-down Cmd+V (keycode 9 = 'v')
        if let down = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: true) {
            down.flags = .maskCommand
            down.post(tap: .cgAnnotatedSessionEventTap)
        }
        // Key-up
        if let up = CGEvent(keyboardEventSource: src, virtualKey: 0x09, keyDown: false) {
            up.flags = .maskCommand
            up.post(tap: .cgAnnotatedSessionEventTap)
        }
        log.debug("Posted Cmd+V")
    }

    private static func restore(pb: NSPasteboard, saved: [(types: [NSPasteboard.PasteboardType], data: [(NSPasteboard.PasteboardType, Data)])]?) {
        guard let saved, !saved.isEmpty else { return }
        pb.clearContents()
        for item in saved {
            let newItem = NSPasteboardItem()
            for (type, data) in item.data {
                newItem.setData(data, forType: type)
            }
            pb.writeObjects([newItem])
        }
    }
}
