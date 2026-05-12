import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var menuBarController: MenuBarController?
    private var dictationCoordinator: DictationCoordinator?
    private var settingsWC: SettingsWindowController?
    private var modelManager: ModelManager?
    private var onboardingGuard: OnboardingGuard?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Belt-and-suspenders: ensure we never appear in the Dock.
        NSApp.setActivationPolicy(.accessory)

        let mm = ModelManager()
        modelManager = mm

        let settings = SettingsWindowController(modelManager: mm)
        settingsWC = settings

        let guard_ = OnboardingGuard(modelManager: mm)
        onboardingGuard = guard_

        let coordinator = DictationCoordinator()
        dictationCoordinator = coordinator

        menuBarController = MenuBarController(
            settingsWindowController: settings,
            dictationCoordinator: coordinator
        )

        // Request microphone permission early, show onboarding if needed
        Task {
            await guard_.requestMicrophonePermission()
            await MainActor.run {
                guard_.checkAndPresent(settingsWindowController: settings)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Stay alive even when all windows are closed — we live in the menu bar.
        false
    }
}
