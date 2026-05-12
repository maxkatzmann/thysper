import AppKit

/// View controller for the floating dictation panel.
///
/// Layout:
///   ┌─────────────────────────────────────┐
///   │  [waveform icon]  text…             │
///   │  Globe=commit · Esc=cancel          │
///   └─────────────────────────────────────┘
final class DictationViewController: NSViewController {

    // Injected by DictationCoordinator
    weak var coordinator: DictationCoordinator?

    // The user-editable text view
    private let scrollView = NSScrollView()
    private let textView = NSTextView()
    private let hintLabel = NSTextField(labelWithString: "Globe key = commit  ·  Esc = cancel")

    // Tracks the last range that speech wrote so we can replace partial results
    private var speechRange: NSRange = NSRange(location: 0, length: 0)
    private var lastPartialText: String = ""
    /// After a commit (or user edit), suppress speech insertions briefly so the model
    /// can't re-emit the just-committed utterance into the wrong position.
    private var suppressSpeechUntil: Date = .distantPast

    /// All text currently in the text view.
    var currentText: String { textView.string }

    // MARK: - View lifecycle

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 620, height: 80))
        container.wantsLayer = true
        view = container

        // Liquid Glass background — sits behind all other subviews.
        let fx = NSVisualEffectView(frame: container.bounds)
        fx.material = .hudWindow
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.autoresizingMask = [.width, .height]
        container.addSubview(fx)

        setupTextView()
        setupHintLabel()
        setupLayout()
    }

    private static let textFont = NSFont.systemFont(ofSize: 20, weight: .regular)
    private var baseTextAttributes: [NSAttributedString.Key: Any] {
        [.font: Self.textFont, .foregroundColor: NSColor.labelColor]
    }

    private func setupTextView() {
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        textView.isEditable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 580, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 8, height: 10)
        // Pin typingAttributes so both speech-inserted and user-typed text share identical styling.
        textView.typingAttributes = baseTextAttributes
        textView.defaultParagraphStyle = NSParagraphStyle.default
        textView.delegate = self

        scrollView.documentView = textView
        view.addSubview(scrollView)
    }

    private func setupHintLabel() {
        hintLabel.font = NSFont.systemFont(ofSize: 11)
        hintLabel.textColor = NSColor.secondaryLabelColor
        hintLabel.alignment = .center
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hintLabel)
    }

    private func setupLayout() {
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
            scrollView.heightAnchor.constraint(lessThanOrEqualToConstant: 280),

            hintLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hintLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hintLabel.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: 2),
            hintLabel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4),
        ])
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(textView)
    }

    // MARK: - Speech transcription

    /// Called by SpeechEngine with each partial/final result.
    /// Replaces the previous partial result with the new text.
    func append(transcription text: String) {
        guard !text.isEmpty else { return }

        // Suppress re-emissions from the model for a brief window after a commit or user edit.
        guard Date() > suppressSpeechUntil else {
            // Silently advance anchor to end so the next non-suppressed result appends cleanly.
            speechRange = NSRange(location: textView.textStorage!.length, length: 0)
            return
        }

        let storage = textView.textStorage!
        // Replace the last partial (tracked by speechRange) with the new text,
        // using explicit attributes so speech text always matches user-typed text.
        let attrStr = NSAttributedString(string: text, attributes: baseTextAttributes)
        storage.replaceCharacters(in: speechRange, with: attrStr)
        let newLength = text.utf16.count
        let newLocation = speechRange.location + newLength
        speechRange = NSRange(location: speechRange.location, length: newLength)

        // Scroll to end
        let endRange = NSRange(location: storage.length, length: 0)
        textView.scrollRangeToVisible(endRange)
        textView.setSelectedRange(NSRange(location: newLocation, length: 0))

        lastPartialText = text
        updateHeight()
    }

    /// Call when a final transcript segment is confirmed — advances the write cursor.
    /// If `addTrailingSpace` is true, appends a space so the next segment starts fresh.
    func commitPartial(addTrailingSpace: Bool = false) {
        let storage = textView.textStorage!
        var loc = speechRange.location + speechRange.length

        if addTrailingSpace && loc == storage.length {
            let lastChar = loc > 0 ? (storage.string as NSString).character(at: loc - 1) : 0
            let needsSpace = lastChar != 0x20 /* space */ && lastChar != 0x0A /* newline */ && lastChar != 0
            if needsSpace {
                let spaceAttr = NSAttributedString(string: " ", attributes: baseTextAttributes)
                storage.replaceCharacters(in: NSRange(location: loc, length: 0), with: spaceAttr)
                loc += 1
            }
        }

        speechRange = NSRange(location: loc, length: 0)
        lastPartialText = ""
        // Give the model ~0.8 s to settle before accepting new partials.
        // Parakeet often re-emits the just-committed utterance as the first partial of the next segment.
        suppressSpeechUntil = Date().addingTimeInterval(0.8)
        textView.setSelectedRange(NSRange(location: loc, length: 0))
    }

    // MARK: - Height management

    private func updateHeight() {
        guard let lm = textView.layoutManager, let tc = textView.textContainer else { return }
        lm.ensureLayout(for: tc)
        let textHeight = lm.usedRect(for: tc).height
        let total = textHeight + textView.textContainerInset.height * 2 + 8 + 20 // + hint label
        (view.window as? DictationPanel)?.resizeToFit(contentHeight: max(total, 80))
    }

    // MARK: - Keyboard handling

    /// Escape via the standard AppKit action message (sent before keyDown).
    override func cancelOperation(_ sender: Any?) {
        coordinator?.cancelPanel()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape — belt-and-suspenders
            coordinator?.cancelPanel()
        } else {
            super.keyDown(with: event)
        }
    }
}

// MARK: - NSTextViewDelegate

extension DictationViewController: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) {
        // Re-anchor speech writes to after where the user is now.
        let selectionEnd = textView.selectedRange().location
        if selectionEnd > speechRange.location + speechRange.length {
            speechRange = NSRange(location: selectionEnd, length: 0)
            lastPartialText = ""
            // Brief suppression so an in-flight partial doesn't overwrite the user's edit.
            suppressSpeechUntil = Date().addingTimeInterval(0.5)
        }
        // Re-apply base attributes to the full string so user-typed text (which may inherit
        // wrong attributes from adjacent speech runs) always looks uniform.
        let storage = textView.textStorage!
        storage.setAttributes(baseTextAttributes, range: NSRange(location: 0, length: storage.length))
        // Restore typingAttributes so the *next* character typed is also correct.
        textView.typingAttributes = baseTextAttributes
        updateHeight()
    }
}
