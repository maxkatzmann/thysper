# Thysper

Thysper is a macOS dictation app built for local, fast, low-friction, mixed voice and keyboard input. It listens for a global hotkey, shows a lightweight floating HUD, transcribes speech in real time with Apple's modern speech APIs, and pastes the finished text back into the frontmost app.

The project targets **macOS 26+** and uses **Swift 6** with strict concurrency enabled.

## What the app does

The core interaction is intentionally simple:

1. Press the configured hotkey, which defaults to the **Globe/Fn key**.
2. A floating dictation panel appears.
3. Speak and watch the transcript update live, with a red cursor indicating the transcription. Whenever the cursor turns blue, you can edit and move the cursor. Continue speaking to insert text at the current cursor position.
4. Press the hotkey again to commit and paste the text into the active app.

By default, a short tap triggers dictation. Holding the key longer than about **0.35 seconds** lets the key behave normally.

## Features

### Menu-bar-first app

- Runs as a **menu bar utility** instead of a dock app.
- Exposes a compact status item with:
  - **Start Dictating**
  - **Settings…**
  - **Quit Thysper**

### Global hotkey dictation

- Supports a **global trigger key** through a `CGEventTap`.
- Current supported trigger keys:
  - **Globe / Fn** (default)
  - **Right Command**
- The hotkey works system-wide once Accessibility permission is granted.

### Floating dictation HUD

- Opens a floating panel centered on the screen containing the cursor.
- Stays lightweight and focused on text entry rather than a full editor window.

### Real-time transcription

- Captures microphone input with `AVAudioEngine`.
- Uses Apple's **SpeechAnalyzer** and **SpeechTranscriber** APIs for live transcription using on-device models.
- Updates partial results in place instead of appending every interim fragment, so the panel stays readable.
- Commits final segments with spacing so the next utterance can continue naturally.

### Editable transcript

- The transcript area is fully editable while dictating.
- Users can:
  - type directly into the panel,
  - move the cursor,
  - cut, copy, paste, and select with standard macOS shortcuts.
- When the user edits or moves the insertion point, Thysper resets the speech session so new speech attaches to the right place instead of drifting.

### Multilingual dictation

- Users can enable one or more supported locales in Settings.
- If multiple languages are enabled, pressing **Tab** inside the dictation panel cycles to the next active language.
- The panel shows a compact language badge when multilingual mode is active.

### Pause and resume behavior

- Thysper monitors transcript inactivity to infer when speech has paused.
- The UI switches between listening and paused states without closing the panel.
- When speech resumes, the app continues transcribing into the existing session.

### Paste workflow optimized for real apps

- On commit, Thysper:
  1. captures the current clipboard contents,
  2. writes the dictated text to the pasteboard,
  3. posts a synthetic **Cmd+V**,
  4. restores the previous clipboard shortly afterward.
- This lets the app insert text into the frontmost application while minimizing clipboard disruption.

### On-device speech workflow

- The app is designed around Apple's on-device speech stack.
- Language/model handling is delegated to the system speech framework.
- No separate server or cloud transcription service is involved in the app architecture.

## Onboarding and first-run experience

Thysper includes a dedicated Settings window with three tabs:

- **Setup**
- **Language**
- **Hotkey**

### Setup tab

The Setup tab is the first-stop onboarding surface and explains the two key permissions the app needs:

#### Accessibility

Accessibility permission is required for:

- the global hotkey event tap,
- synthetic keyboard events used for paste.

If permission is missing, Thysper can prompt macOS to open the relevant System Settings area.

#### Microphone

Microphone permission is required for live audio capture through `AVAudioEngine`.

### When onboarding appears

At launch, the app checks whether prerequisites are met. If required setup is missing, it opens the Settings window so the user can complete onboarding instead of silently failing in the background.

### Language setup

The Language tab lists supported speech locales and lets the user enable a subset for dictation. If more than one language is enabled, the dictation panel exposes in-session cycling with **Tab**.

### Hotkey setup

The Hotkey tab allows switching the global trigger key between the supported options and explains the tap-vs-hold behavior.

## Permissions and platform requirements

### Requirements

- **macOS 26 or newer**
- Microphone access
- Accessibility access

### Why the app is not sandboxed

Thysper is built with app sandboxing disabled because it needs capabilities that are central to the product:

- global keyboard event monitoring,
- synthetic key posting for paste,
- direct interaction with the active application context.

## How to use the app

### Start dictation

Use either of these:

- press the configured hotkey,
- choose **Start Dictating** from the menu bar menu.

### During dictation

- Speak normally; partial text appears live.
- Edit the text manually if needed.
- Press **Esc** to cancel.
- Press **Tab** to switch languages if multiple languages are enabled.

### Finish dictation

Press the hotkey again. Thysper closes the panel and pastes the accumulated text into the frontmost app.

## Build and run

The Xcode project is **generated**. Do not treat `Thysper.xcodeproj` as the source of truth; update `project.yml` instead.

```bash
make gen
make build
make run
make open
make clean
```

### Command reference

| Command | Purpose |
| --- | --- |
| `make gen` | Regenerate `Thysper.xcodeproj` from `project.yml` |
| `make build` | Generate the project and build the app |
| `make run` | Build and launch the app |
| `make open` | Generate and open the project in Xcode |
| `make clean` | Remove generated project and build artifacts |

### Xcode / shell environment note

The Makefile clears a few `GIT_CONFIG_*` environment variables before invoking `xcodegen` and `xcodebuild`. This works around a package-resolution issue seen with newer Xcode and shell setups. If you invoke `xcodebuild` manually, use the same unset step first:

```bash
unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0
```

## Architecture overview

Thysper is intentionally small and centered around a single dictation flow.

```text
AppDelegate
├── LanguageManager
├── SettingsWindowController
├── OnboardingGuard
├── MenuBarController
└── DictationCoordinator
    ├── HotkeyManager
    ├── DictationPanel
    │   └── DictationViewController
    └── SpeechEngine
        └── SpeechAnalyzer / SpeechTranscriber
```

## Core components

### `AppDelegate`

Bootstraps the application and wires together:

- language management,
- settings,
- onboarding,
- menu bar UI,
- dictation coordination.

It also ensures the app runs as an accessory-style menu-bar app rather than a dock-based app.

### `MenuBarController`

Owns the `NSStatusItem` and menu contents. It is the user-visible entry point outside the global hotkey.

### `OnboardingGuard`

Evaluates whether the app is ready to use and presents Settings when required setup is missing. Its job is to keep the first-run experience explicit and recoverable.

### `SettingsWindowController`

Builds the full settings UI in AppKit. This window handles setup guidance, language selection, and hotkey choice preferences.

### `LanguageManager`

Tracks:

- all supported locales,
- the user-enabled locale subset,
- the currently active locale.

It also creates the `SpeechTranscriber` for the active locale and persists language preferences to `UserDefaults`.

### `HotkeyManager`

Listens for `flagsChanged` events through a global event tap and translates short taps into a dictation trigger. It also retries event-tap creation when Accessibility access becomes available.

### `DictationCoordinator`

This is the main orchestrator for the dictation lifecycle. It handles:

- opening the HUD,
- starting/stopping the speech engine,
- switching languages,
- responding to pause/resume events,
- committing and pasting text,
- canceling the session.

### `DictationPanel`

A floating `NSPanel` that hosts the dictation UI. It is responsible for window behavior such as placement, sizing, and keyboard command forwarding.

### `DictationViewController`

Owns the text-editing experience inside the panel. It is where most of the UX logic lives, including:

- displaying live transcript text,
- replacing interim partials in place,
- tracking the current speech insertion range,
- suppressing stale speech results after commits or user edits,
- managing the hint row and language badge,
- handling Escape and Tab behavior.

### `SpeechEngine`

An actor-based speech pipeline that:

- starts and stops `AVAudioEngine`,
- converts audio formats when needed,
- feeds audio buffers into `SpeechAnalyzer`,
- reads `SpeechTranscriber` results,
- detects pauses based on transcript inactivity,
- resets analysis sessions between utterances.

### `PasteCoordinator`

Encapsulates the paste strategy: temporary clipboard replacement, synthetic `Cmd+V`, and clipboard restoration.

## Dictation lifecycle

The end-to-end flow looks like this:

1. `HotkeyManager` detects a short tap on the configured trigger key.
2. `DictationCoordinator` opens `DictationPanel`.
3. `DictationViewController` becomes first responder so the user can type immediately.
4. `SpeechEngine` starts audio capture and speech analysis.
5. Partial transcript results stream into the text view and replace the previous partial range.
6. Final transcript segments are committed and optionally followed by a trailing space.
7. When the user presses the hotkey again, the panel closes and `PasteCoordinator` inserts the text into the frontmost app.

## Important implementation details

### Swift concurrency model

- The project uses **Swift 6**.
- `SpeechEngine` is an `actor`.
- UI-facing controllers such as `DictationCoordinator`, `LanguageManager`, `MenuBarController`, and `OnboardingGuard` are `@MainActor`.
- Speech callbacks may arrive off the main thread, so UI updates are explicitly dispatched back to the main queue.

### Partial transcript replacement

Instead of appending each partial hypothesis, the app keeps track of the current in-progress range and replaces it as the recognizer refines the transcript. This avoids the noisy "partial1 partial2 partial3" effect common in naive live transcription UIs.

### Session reset after final speech segments

After a final segment is committed, the speech session is reset. This clears accumulated recognition context so the next utterance does not inherit too much history from the last one.

### Suppression window after commits and edits

After committing text or when the user moves the cursor, the app briefly suppresses incoming speech insertions. This prevents late-arriving recognizer output from being inserted into the wrong spot.

### Inactivity-based pause detection

Pausing is based on the absence of non-empty transcript updates rather than raw audio amplitude. That aligns the UI more closely with actual recognition activity and avoids overreacting to noise.

## Project structure

```text
Sources/Thysper/
├── App/          # App entry point and delegate
├── Dictation/    # Floating HUD, coordinator, and editor UI
├── Hotkey/       # Global hotkey detection
├── MenuBar/      # Status item and menu
├── Onboarding/   # First-run readiness checks
├── Paste/        # Clipboard-preserving paste flow
├── Settings/     # Settings window and language management
├── Speech/       # Speech engine and recognition pipeline
└── Resources/    # Info.plist and entitlements
```

## Current state of the project

- The app is already functional as a local macOS dictation utility.
- There are currently **no automated tests** in the repository.
- The generated Xcode project should be considered build output; `project.yml` is the canonical project configuration.

## Notes for contributors

- Prefer editing **`project.yml`** over the generated Xcode project.
- Use the existing AppKit architecture and logging style.
- Follow the current concurrency boundaries carefully, especially around `SpeechEngine` callbacks and UI updates.
