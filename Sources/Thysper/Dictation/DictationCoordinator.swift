import AppKit

/// Coordinates the full dictation lifecycle:
/// hotkey → show panel → start speech → commit/paste or cancel.
@MainActor
final class DictationCoordinator {

    private let hotkeyManager = HotkeyManager()
    private let languageManager: LanguageManager
    private var panel: DictationPanel?
    private var speechEngine: SpeechEngine?

    private enum State { case idle, listening, paused }
    private var state: State = .idle

    init(languageManager: LanguageManager) {
        self.languageManager = languageManager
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
        languageManager.resetActiveLocale()
        let vc = DictationViewController()
        vc.coordinator = self
        let p = DictationPanel(contentViewController: vc)
        p.positionNearCursor()
        p.makeKeyAndOrderFront(nil)
        panel = p
        vc.setListening(true)
        updateLanguageBadge()
        startSpeech()
    }

    func cancelPanel() {
        guard state != .idle else { return }
        stopSpeech()
        panel?.orderOut(nil)
        panel = nil
        state = .idle
    }

    /// Called when the user edits the text field — resets the ASR session so
    /// the model's accumulated context for the previous utterance is discarded.
    func userDidType() {
        Task { await speechEngine?.resetSession() }
    }

    /// Tab key handler: cycle to the next enabled language and restart the ASR session.
    func switchLanguage() {
        guard languageManager.enabledLocales.count > 1 else { return }
        languageManager.cycleToNextLocale()
        updateLanguageBadge()
        Task { await speechEngine?.resetSession() }
    }

    private func updateLanguageBadge() {
        let vc = panel?.contentViewController as? DictationViewController
        let multiLang = languageManager.enabledLocales.count > 1
        if multiLang {
            let code = languageManager.activeLocale.language.languageCode?.identifier.uppercased()
            vc?.setLanguageBadge(code)
        } else {
            vc?.setLanguageBadge(nil)
        }
        vc?.setHint(showTab: multiLang)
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
        state = .idle
        guard !text.isEmpty else { return }
        PasteCoordinator.paste(text: text)
    }

    // MARK: - Speech

    private func startSpeech() {
        let engine = SpeechEngine(languageManager: languageManager)
        self.speechEngine = engine

        Task {
            do {
                try await engine.start(callbacks: SpeechEngine.Callbacks(
                    onPartialTranscript: { [weak self] text in
                        DispatchQueue.main.async {
                            guard let self, self.state == .listening else { return }
                            (self.panel?.contentViewController as? DictationViewController)?
                                .append(transcription: text, locale: self.languageManager.activeLocale)
                        }
                    },
                    onFinalTranscript: { [weak self] text in
                        DispatchQueue.main.async {
                            guard let self else { return }
                            let vc = self.panel?.contentViewController as? DictationViewController
                            if !text.isEmpty { vc?.append(transcription: text, locale: self.languageManager.activeLocale) }
                            vc?.commitPartial(addTrailingSpace: true)
                        }
                    },
                    onSilenceDetected: { [weak self] in
                        DispatchQueue.main.async {
                            guard let self, self.state == .listening else { return }
                            self.state = .paused
                            (self.panel?.contentViewController as? DictationViewController)?.setListening(false)
                        }
                    },
                    onSpeechResumed: { [weak self] in
                        DispatchQueue.main.async {
                            guard let self, self.state == .paused else { return }
                            self.state = .listening
                            (self.panel?.contentViewController as? DictationViewController)?.setListening(true)
                        }
                    }
                ))
            } catch {
                // Speech engine failed to start — nothing to show without the HUD.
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
