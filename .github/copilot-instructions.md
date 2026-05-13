# Thysper — Copilot Instructions

## What the app does
Thysper is a macOS menu-bar dictation app. A global hotkey (Globe key or Right Command by default) triggers a floating HUD panel; the user speaks, Apple's on-device `SpeechAnalyzer` framework transcribes in real time with multilingual support, and pressing the hotkey again pastes the text into the frontmost app via synthetic Cmd+V.

## Build & run

> The Xcode project (`Thysper.xcodeproj`) is **generated** — edit `project.yml`, not the project file directly.

```bash
make gen      # Regenerate Thysper.xcodeproj from project.yml (required after any project.yml change)
make build    # gen + xcodebuild (Debug, arm64); output filtered to errors/warnings/status lines
make run      # build + open .app
make open     # gen + open in Xcode (for UI/debugging work)
make clean    # remove .build/xcode and Thysper.xcodeproj
```

There are no automated tests at this time.

### Xcode 26 / oh-my-zsh workaround
The Makefile unsets `GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_0`, and `GIT_CONFIG_VALUE_0` before every xcodebuild/xcodegen call to work around a known package-resolution breakage. If you run xcodebuild directly, prefix with `unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0`.

## Architecture

```
AppDelegate
├── LanguageManager       — locale selection, SpeechTranscriber locale queries, AssetInventory install
├── SettingsWindowController
├── OnboardingGuard       — shows Settings at launch if Accessibility/mic/language-asset prereqs missing
├── MenuBarController     — NSStatusItem + menu
└── DictationCoordinator  (@MainActor) — owns the full dictation lifecycle
    ├── HotkeyManager     — CGEventTap on Globe/Right-Cmd (requires Accessibility permission)
    ├── DictationPanel    — borderless floating NSPanel (glass HUD)
    │   └── DictationViewController — editable NSTextView + hint label
    └── SpeechEngine      (actor) — AVAudioEngine tap → SpeechAnalyzer → callbacks
        └── SpeechAnalyzer / SpeechTranscriber  (Speech.framework, macOS 26+)
```

**Dictation lifecycle:**
1. `HotkeyManager` fires `hotkeyTriggered()` → `DictationCoordinator.handleHotkey()`
2. First press: opens `DictationPanel`, starts `SpeechEngine`
3. Partials stream into `DictationViewController.append(transcription:)`, replacing the previous partial in-place (tracked by `speechRange`)
4. On ASR final segment (`result.isFinal == true`): `commitPartial(addTrailingSpace: true)` advances the write cursor; `SpeechEngine.resetSession()` creates a fresh `SpeechAnalyzer` to clear accumulated ASR context
5. Second hotkey press (or silence timeout triggers pause state): `commitAndPaste()` → `PasteCoordinator.paste(text:)`
6. `PasteCoordinator` saves the clipboard, writes the text, posts synthetic Cmd+V, then restores the clipboard after 400 ms

## Key conventions

### Concurrency
- **Swift 6 strict concurrency** (`SWIFT_STRICT_CONCURRENCY: targeted`).
- `SpeechEngine` is a Swift `actor`; `DictationCoordinator`, `LanguageManager`, `OnboardingGuard`, `MenuBarController` are all `@MainActor`.
- `SpeechEngine` callbacks (`onPartialTranscript`, `onFinalTranscript`, etc.) arrive on **an arbitrary thread**. Every callback that touches UI must dispatch to `DispatchQueue.main`.
- `HotkeyManager` is `@unchecked Sendable` (uses a `nonisolated(unsafe) static var _instance` for the C callback bridge); don't add mutable state to it without care.
- `AVAudioPCMBuffer` is declared `@unchecked @retroactive Sendable` in `SpeechEngine.swift` to allow sending buffers across actor boundaries; it is safe because buffers are not mutated concurrently.

### Audio pipeline
`AVAudioEngine` installs a tap on its input node. The tap closure yields `AVAudioPCMBuffer` objects to an `AsyncStream<AVAudioPCMBuffer>` continuation (no `Task` creation inside the tap — this avoids Swift 6 `sending` data-race warnings). A `bufferTask` in the actor reads from that stream and calls `handleBuffer(_:)` which:
1. Yields an `AnalyzerInput(buffer:)` to the `SpeechAnalyzer` input stream
2. Computes amplitude RMS for the VAD state machine

### ASR session reset rule
After every final transcript segment (`result.isFinal`), `SpeechEngine.resetSession()` is called. This tears down the current `SpeechAnalyzer` + `AsyncStream` and creates new ones. This clears accumulated ASR context so prior utterances don't bleed into the next segment.

### Language management
`LanguageManager` wraps `SpeechTranscriber.installedLocales` / `supportedLocales` (both async static properties) and `AssetInventory` for downloading on-device models. The selected locale is persisted to `UserDefaults("speechLocale")`. Onboarding checks `languageManager.isAssetReady` before allowing dictation to start.

### Speech suppression window
After committing or resetting, `DictationViewController` sets `suppressSpeechUntil` (0.3–0.5 s) so that in-flight ASR results from the previous segment don't insert at the wrong position. During suppression, `append(transcription:)` silently advances the anchor to end instead of inserting.

### Partial transcript tracking
`speechRange` in `DictationViewController` tracks the `NSRange` of the current in-progress (not yet committed) speech text. Each new partial **replaces** the previous partial (using `replaceCharacters(in: speechRange, with:)`) rather than appending.

### No sandbox
`ENABLE_APP_SANDBOX: NO` — the app requires Accessibility permission (for CGEventTap and posting Cmd+V) and microphone access. Both are requested via `OnboardingGuard` at first launch.

### Logging
Use `Logger(subsystem: "com.thysper", category: "<ClassName>")`. Never use `print()`.

### Project configuration
All project settings live in `project.yml` (XcodeGen). Do **not** edit `Thysper.xcodeproj` by hand — it is regenerated by `make gen` and is not committed. `Speech.framework` auto-links on `import Speech`; no explicit dependency entry in `project.yml` is required.
