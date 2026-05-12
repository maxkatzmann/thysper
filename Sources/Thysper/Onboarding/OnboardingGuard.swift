import AppKit
import AVFoundation

/// Checks first-launch prerequisites and shows the onboarding/settings window if needed.
///
/// Prerequisites:
///  1. Accessibility permission (required for CGEventTap & CGEvent paste)
///  2. Microphone permission (required for AVAudioEngine)
///  3. Parakeet model downloaded
@MainActor
final class OnboardingGuard {

    private weak var settingsWC: SettingsWindowController?
    private let modelManager: ModelManager

    init(modelManager: ModelManager) {
        self.modelManager = modelManager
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
        return !hasAccessibility || !hasModelDownloaded
    }

    var hasAccessibility: Bool { AXIsProcessTrusted() }

    var hasMicrophonePermission: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    var hasModelDownloaded: Bool {
        modelManager.isDownloaded(modelId: ModelManager.defaultModelId)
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
