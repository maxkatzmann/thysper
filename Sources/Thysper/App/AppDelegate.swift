import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var menuBarController: MenuBarController?
    private var dictationCoordinator: DictationCoordinator?
    private var settingsWC: SettingsWindowController?
    private var languageManager: LanguageManager?
    private var onboardingGuard: OnboardingGuard?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Belt-and-suspenders: ensure we never appear in the Dock.
        NSApp.setActivationPolicy(.accessory)

        let lm = LanguageManager()
        languageManager = lm

        let settings = SettingsWindowController(languageManager: lm)
        settingsWC = settings

        let guard_ = OnboardingGuard(languageManager: lm)
        onboardingGuard = guard_

        let coordinator = DictationCoordinator(languageManager: lm)
        dictationCoordinator = coordinator

        menuBarController = MenuBarController(
            settingsWindowController: settings,
            dictationCoordinator: coordinator
        )

        // Show onboarding if any prerequisite is missing (no eager mic request)
        guard_.checkAndPresent(settingsWindowController: settings)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Stay alive even when all windows are closed — we live in the menu bar.
        false
    }
}
