import AppKit
import AVFoundation
import Speech

/// Checks first-launch prerequisites and shows the onboarding/settings window if needed.
///
/// Prerequisites:
///  1. Accessibility permission (required for CGEventTap & CGEvent paste)
///  2. Microphone permission (required for AVAudioEngine)
///
/// Note: No language asset installation is required — SpeechAnalyzer manages
/// on-device models automatically.
@MainActor
final class OnboardingGuard {

    private weak var settingsWC: SettingsWindowController?

    init(languageManager: LanguageManager) {
        // languageManager kept for API compatibility; not needed for onboarding checks.
        _ = languageManager
    }

    /// Call at app launch. Shows settings/onboarding if any prerequisite is missing.
    func checkAndPresent(settingsWindowController: SettingsWindowController) {
        self.settingsWC = settingsWindowController

        if needsOnboarding() {
            settingsWindowController.showWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    var isReady: Bool { !needsOnboarding() }

    // MARK: - Permission checks

    private func needsOnboarding() -> Bool {
        return !hasAccessibility
    }

    var hasAccessibility: Bool { AXIsProcessTrusted() }

    var hasMicrophonePermission: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    /// Request microphone permission (async). Call early in app launch.
    func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}
