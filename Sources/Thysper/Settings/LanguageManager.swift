import Foundation
import Speech
import os

/// Manages the set of enabled languages and the active language for SpeechAnalyzer.
///
/// - `allSupportedLocales` — full list sourced from SFSpeechRecognizer (sync, stable).
/// - `enabledLocales`      — user-selected subset, persisted to UserDefaults.
/// - `activeLocale`        — the locale currently fed to SpeechTranscriber.
/// - `cycleToNextLocale()` — advances the active locale through the enabled list.
@MainActor
final class LanguageManager: ObservableObject {

    private let log = Logger(subsystem: "com.thysper", category: "LanguageManager")

    private static let enabledKey = "enabledLocaleIdentifiers"
    private static let activeIndexKey = "activeLocaleIndex"

    // MARK: - Published state

    /// Full list of locales supported by the device's speech framework, sorted by display name.
    let allSupportedLocales: [Locale] = {
        SFSpeechRecognizer.supportedLocales()
            .sorted { LanguageManager.displayName($0) < LanguageManager.displayName($1) }
    }()

    /// Ordered subset the user has enabled for language cycling.
    @Published var enabledLocales: [Locale]

    /// The locale currently used by SpeechTranscriber (index into enabledLocales).
    @Published private(set) var activeLocale: Locale

    private var activeLocaleIndex: Int = 0

    // MARK: - Init

    init() {
        let stored = UserDefaults.standard.stringArray(forKey: Self.enabledKey) ?? []
        let supported = SFSpeechRecognizer.supportedLocales()
        let resolved: [Locale]
        if !stored.isEmpty {
            // Keep only identifiers that are still supported, in original order.
            resolved = stored.compactMap { id in
                let candidate = Locale(identifier: id)
                return supported.contains(candidate) ? candidate : nil
            }
        } else {
            // Default: current locale if supported, otherwise English.
            let current = Locale.current
            if supported.contains(current) {
                resolved = [current]
            } else if supported.contains(Locale(identifier: "en-US")) {
                resolved = [Locale(identifier: "en-US")]
            } else {
                resolved = []
            }
        }
        enabledLocales = resolved
        let savedIndex = UserDefaults.standard.integer(forKey: Self.activeIndexKey)
        let clampedIndex = resolved.isEmpty ? 0 : min(savedIndex, resolved.count - 1)
        activeLocaleIndex = clampedIndex
        activeLocale = resolved.indices.contains(clampedIndex) ? resolved[clampedIndex] : (resolved.first ?? Locale(identifier: "en-US"))
        log.info("LanguageManager init: \(resolved.count) enabled locale(s), active=\(self.activeLocale.identifier)")
    }

    // MARK: - Public API

    /// Update the set of enabled locales (called from Settings).
    func setEnabledLocales(_ locales: [Locale]) {
        enabledLocales = locales
        UserDefaults.standard.set(locales.map(\.identifier), forKey: Self.enabledKey)
        // If the current active locale is no longer enabled, reset to first.
        if !locales.contains(activeLocale) {
            activeLocaleIndex = 0
            activeLocale = locales.first ?? Locale(identifier: "en-US")
            UserDefaults.standard.set(0, forKey: Self.activeIndexKey)
        }
        log.info("Enabled locales updated: \(locales.map(\.identifier))")
    }

    /// Advance the active locale to the next one in the enabled list.
    /// No-op if fewer than 2 locales are enabled.
    /// Returns the new active locale (for display).
    @discardableResult
    func cycleToNextLocale() -> Locale {
        guard enabledLocales.count > 1 else { return activeLocale }
        activeLocaleIndex = (activeLocaleIndex + 1) % enabledLocales.count
        activeLocale = enabledLocales[activeLocaleIndex]
        UserDefaults.standard.set(activeLocaleIndex, forKey: Self.activeIndexKey)
        log.info("Language cycled to \(self.activeLocale.identifier)")
        return activeLocale
    }

    /// No-op — active locale is now persisted across sessions.
    func resetActiveLocale() {}

    /// Creates a `SpeechTranscriber` for the currently active locale.
    func makeTranscriber() async -> SpeechTranscriber {
        let target = await resolvedLocale(for: activeLocale)
        return SpeechTranscriber(locale: target, preset: .progressiveTranscription)
    }

    // MARK: - Helpers

    static func displayName(_ locale: Locale) -> String {
        locale.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    private func resolvedLocale(for locale: Locale) async -> Locale {
        if let match = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            return match
        }
        return await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US"))
            ?? Locale(identifier: "en-US")
    }
}
