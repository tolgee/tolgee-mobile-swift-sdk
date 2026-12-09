import Foundation

/// An immutable copy of the translation state that `Tolgee.translate` reads.
///
/// `Tolgee` is `@MainActor`, but `Bundle.localizedString(forKey:value:table:)` is called by
/// the system on arbitrary threads (AVFoundation, UIKit, Foundation...), often while those
/// frameworks hold their own internal locks. Hopping to the main thread synchronously from
/// there (`DispatchQueue.main.sync`) can deadlock the app. Instead, `Tolgee` publishes a
/// snapshot after each completed update. Lookups on every thread read that snapshot.
struct TranslationSnapshot: Sendable {
    /// table - [key - TranslationEntry]
    var translations: [String: [String: TranslationEntry]] = [:]
    /// The local (`.lproj`) language to fall back to, when a custom locale is set.
    var customLocalLanguage: String? = nil
}

/// Thread-safe holder of the latest ``TranslationSnapshot``.
///
/// The lock is a leaf lock: nothing is called while it is held except dictionary
/// reads and writes, so it can't take part in a lock-order inversion with the caller.
final class TranslationSnapshotStore: @unchecked Sendable {

    private let lock = NSLock()
    private var snapshot = TranslationSnapshot()
    /// "<reference bundle path>|<language>" - localized `.lproj` bundle (or NSNull when missing)
    private var localizedBundles: [String: Any] = [:]

    /// The store published by `Tolgee.shared`, read by the swizzled `Bundle` method.
    static let shared = TranslationSnapshotStore()

    init() {}

    /// Replaces the published snapshot. Called by `Tolgee` on the main actor.
    func publish(_ newSnapshot: TranslationSnapshot) {
        lock.lock()
        snapshot = newSnapshot
        lock.unlock()
    }

    /// Returns the latest published snapshot. Safe to call from any thread.
    func current() -> TranslationSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return snapshot
    }

    /// Thread-safe equivalent of `BundleRepository.bundle(for:referenceBundle:)`.
    func localizedBundle(for language: String, referenceBundle: Bundle) -> Bundle? {
        let cacheKey = referenceBundle.bundlePath + "|" + language

        lock.lock()
        let cached = localizedBundles[cacheKey]
        lock.unlock()

        if let bundle = cached as? Bundle {
            return bundle
        }
        if cached is NSNull {
            return nil
        }

        // Resolve outside the lock: Bundle lookups may take Foundation's own locks.
        let resolved = referenceBundle.path(forResource: language, ofType: "lproj")
            .flatMap(Bundle.init(path:))

        lock.lock()
        localizedBundles[cacheKey] = resolved ?? NSNull()
        lock.unlock()

        return resolved
    }

    /// Translates `key` using only the snapshot, without touching main-actor state.
    /// Safe to call from any thread.
    ///
    /// Mirrors what `Tolgee.translate(_:table:bundle:)` does for a call without format
    /// arguments and with the default locale, which is how the swizzled
    /// `Bundle.localizedString(forKey:value:table:)` calls it.
    func translate(_ key: String, table: String?, bundle: Bundle, fallback: (Bundle) -> String) -> String {
        let snapshot = current()

        // Without format arguments, only simple entries can be returned from CDN data:
        // plural entries need a number to pick a variant, so they fall back to the bundle,
        // exactly as on the main thread.
        if case .simple(let string) = snapshot.translations[table ?? ""]?[key] {
            return string
        }

        var bundle = bundle
        if let customLocalLanguage = snapshot.customLocalLanguage,
            let replacementBundle = localizedBundle(
                for: customLocalLanguage, referenceBundle: bundle)
        {
            bundle = replacementBundle
        }

        return fallback(bundle)
    }
}
