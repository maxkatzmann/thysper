import AppKit

/// Coordinates the full dictation lifecycle:
/// hotkey → show panel → start speech → commit/paste or cancel.
@MainActor
final class DictationCoordinator {

    private let hotkeyManager = HotkeyManager()
    private var panel: DictationPanel?
    private var speechEngine: SpeechEngine?
    private var cursorHUD: CursorHUD?

    private enum State { case idle, listening, paused }
    private var state: State = .idle

    init() {
        hotkeyManager.delegate = self
    }

    // MARK: - Hotkey entry point

    func handleHotkey() {
        switch state {
        case .idle:
            openPanel()
        case .listening, .paused:
            commitAndPaste()
        }
    }

    // MARK: - Panel lifecycle

    private func openPanel() {
        state = .listening
        let vc = DictationViewController()
        vc.coordinator = self
        let p = DictationPanel(contentViewController: vc)
        p.positionNearCursor()
        p.makeKeyAndOrderFront(nil)
        panel = p
        cursorHUD = CursorHUD()
        cursorHUD?.show(status: "Listening…")
        startSpeech()
    }

    func cancelPanel() {
        guard state != .idle else { return }
        stopSpeech()
        panel?.orderOut(nil)
        panel = nil
        cursorHUD?.hide()
        cursorHUD = nil
        state = .idle
    }

    /// Called when the user edits the text field — resets the ASR session so
    /// the model's accumulated context for the previous utterance is discarded.
    func userDidType() {
        Task { await speechEngine?.resetSession() }
    }

    private func commitAndPaste() {
        guard let vc = panel?.contentViewController as? DictationViewController else {
            cancelPanel()
            return
        }
        let text = vc.currentText
        stopSpeech()
        panel?.orderOut(nil)
        panel = nil
        cursorHUD?.hide()
        cursorHUD = nil
        state = .idle
        guard !text.isEmpty else { return }
        PasteCoordinator.paste(text: text)
    }

    // MARK: - Speech

    private func startSpeech() {
        let engine = SpeechEngine()
        self.speechEngine = engine

        Task {
            do {
                try await engine.start(callbacks: SpeechEngine.Callbacks(
                    onPartialTranscript: { [weak self] text in
                        DispatchQueue.main.async {
                            guard let self, self.state == .listening else { return }
                            (self.panel?.contentViewController as? DictationViewController)?.append(transcription: text)
                        }
                    },
                    onFinalTranscript: { [weak self] text in
                        DispatchQueue.main.async {
                            guard let self else { return }
                            let vc = self.panel?.contentViewController as? DictationViewController
                            if !text.isEmpty { vc?.append(transcription: text) }
                            vc?.commitPartial(addTrailingSpace: true)
                        }
                    },
                    onSilenceDetected: { [weak self] in
                        DispatchQueue.main.async {
                            guard let self, self.state == .listening else { return }
                            self.state = .paused
                            self.cursorHUD?.show(status: "Paused")
                        }
                    },
                    onSpeechResumed: { [weak self] in
                        DispatchQueue.main.async {
                            guard let self, self.state == .paused else { return }
                            self.state = .listening
                            self.cursorHUD?.show(status: "Listening…")
                        }
                    }
                ))
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.cursorHUD?.show(status: "⚠︎ \(error.localizedDescription)")
                }
            }
        }
    }

    private func stopSpeech() {
        Task { await speechEngine?.stop() }
        speechEngine = nil
    }
}

// MARK: - HotkeyManagerDelegate

extension DictationCoordinator: HotkeyManagerDelegate {
    func hotkeyTriggered() {
        handleHotkey()
    }
}
