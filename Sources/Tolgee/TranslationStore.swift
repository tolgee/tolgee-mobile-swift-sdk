import Foundation

/// Everything a string lookup reads: the translations from the CDN, the custom locale and the
/// localized bundles. Safe to use from any thread.
///
/// `Tolgee` lives on the main actor, but the swizzled `Bundle` method looks strings up on
/// whichever thread asks, at times while that thread holds a lock the main thread is waiting
/// for. So what a lookup reads is kept here, behind a lock that is never held while calling out.
///
/// Every update is one locked step, so that a lookup on another thread sees the state before it
/// or after it, never a part of it.
final class TranslationStore: Sendable {

    private struct State {
        // table - [key - TranslationEntry]
        var translations: [String: [String: TranslationEntry]] = [:]
        var customLocale: Locale? = nil
    }

    private let state = Locked(State())
    // TODO: Make bundle repository mockable for testing
    private let bundleRepository = BundleRepository()

    // MARK: - Updating

    /// Replaces all the tables and the custom locale.
    func replace(translations: [String: [String: TranslationEntry]], customLocale: Locale?) {
        state.withLock { $0 = State(translations: translations, customLocale: customLocale) }
    }

    /// Replaces the given tables and keeps the others.
    func merge(_ tables: [String: [String: TranslationEntry]]) {
        state.withLock { $0.translations.merge(tables) { _, new in new } }
    }

    func removeAllTranslations() {
        state.withLock { $0.translations.removeAll() }
    }

    func setCustomLocale(_ customLocale: Locale?) {
        state.withLock { $0.customLocale = customLocale }
    }

    // MARK: - Reading

    /// The locale set in place of the system one, if any.
    var customLocale: Locale? {
        state.withLock { $0.customLocale }
    }

    /// The entry the CDN has for a key.
    func entry(forKey key: String, table: String?) -> TranslationEntry? {
        state.withLock { $0.translations[table ?? ""]?[key] }
    }

    /// The `.lproj` bundle a locale resolves to within `bundle`, see ``BundleRepository``.
    func localizedBundle(for locale: Locale, in bundle: Bundle) -> Bundle? {
        bundleRepository.localizedBundle(for: locale, in: bundle)
    }

    /// The lookup behind the swizzled `Bundle.localizedString(forKey:value:table:)`.
    ///
    /// Returns what `Tolgee.translate` returns for a call without arguments.
    func localizedString(
        forKey key: String, value: String?, table: String?, bundle: Bundle
    ) -> String {
        let (entry, customLocale) = state.withLock {
            ($0.translations[table ?? ""]?[key], $0.customLocale)
        }

        // A plural entry needs a number to pick a variant, so only a simple one is used here.
        if case .simple(let string) = entry {
            return string
        }

        var bundle = bundle
        if let customLocale,
            let localizedBundle = bundleRepository.localizedBundle(for: customLocale, in: bundle)
        {
            bundle = localizedBundle
        }

        return bundle.originalLocalizedString(forKey: key, value: value, table: table)
    }
}
