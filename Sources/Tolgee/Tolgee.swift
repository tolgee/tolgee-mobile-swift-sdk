import Combine
import Foundation

// FIXME: This should be a struct to avoid breaking changes when adding a new case
// Or use that unfrozen enums feature when available

/// Errors that can occur within the Tolgee SDK.
public enum TolgeeError: Error {
    case invalidJSONString
    case translationNotFound
    case unsupportedLocale
    case sdkNotInitialized
}

/// What a string lookup reads.
private struct LookupState: Sendable {
    // table - [key - TranslationEntry]
    var translations: [String: [String: TranslationEntry]] = [:]
    var customLocale: Locale? = nil
}

/// The main Tolgee SDK class for handling localization and translations.
///
/// Tolgee provides a modern localization solution that supports:
/// - Remote translation loading from CDN
/// - Namespace-based translation organization
/// - Fallback to bundle-based localizations
/// - Automatic language detection from device settings
///
/// ## Quick Start
/// ```swift
/// // Automatic language detection (recommended for production)
/// Tolgee.shared.initialize(
///     cdn: URL(string: "https://cdn.tolgee.io/your-project-id")!
/// )
///
/// // Fetch latest translations
/// await Tolgee.shared.remoteFetch()
///
/// // Use translations in your app
/// let greeting = Tolgee.shared.translate("hello_world")
/// let personalGreeting = Tolgee.shared.translate("hello_name", "Alice")
/// ```
@MainActor
public final class Tolgee {
    /// Shared singleton instance of Tolgee for convenient access throughout your app.
    public static let shared = Tolgee(
        urlSession: URLSession(configuration: .default),
        cache: FileCache(),
        appVersionSignature: getAppVersionSignature(),
        bundleForLanguageDetection: .main)

    /// Behind a lock instead of on the main actor, as the swizzled `Bundle` method looks strings
    /// up on whichever thread asks. An update is applied in one locked step, so that a lookup on
    /// another thread sees the state before it or after it, never a part of it.
    nonisolated private let lookupState = Locked(LookupState())
    private var cdnEtags: [String: String] = [:]
    private var cdnURL: URL?

    private var language: String?
    private var namespaces: Set<String> = []

    private var customLocale: Locale? {
        lookupState.withLock { $0.customLocale }
    }

    /// The active locale used by the SDK.
    ///
    /// This property returns the current locale being used by the Tolgee SDK:
    /// - If a custom locale has been set via ``initialize(cdn:locale:language:namespaces:enableDebugLogs:)``
    ///   or ``setCustomLocale(_:language:)``, that locale is returned
    /// - Otherwise, returns the system's current locale (`Locale.current`)
    public var locale: Locale {
        if let customLocale {
            return customLocale
        } else {
            return Locale.current
        }
    }

    private let logger = TolgeeLog()

    private let fetchCdnService: FetchCdnService
    private let cache: CacheProtocol
    // TODO: Make bundle repository mockable for testing
    nonisolated private let bundleRepository = BundleRepository()
    private let bundleForLanguageDetection: Bundle

    /// Indicates whether the Tolgee SDK has been initialized.
    ///
    /// This property becomes `true` after the first successful call to `initialize(cdn:locale:language:namespaces:enableDebugLogs:)`.
    /// Subsequent initialization attempts will be ignored while this remains `true`.
    private(set) public var isInitialized = false

    /// The timestamp of the last successful translation fetch from the CDN.
    ///
    /// This property is `nil` until the first successful CDN fetch completes. It's updated
    /// each time translations are successfully retrieved from the remote CDN via `remoteFetch()`.
    private(set) public var lastFetchDate: Date?

    private var appVersionSignature: String? = nil

    private var onTranslationsUpdatedSubscribers: [ContinuationWrapper<()>] = []
    /// Creates a stream for observing when translations are updated.
    ///
    /// This stream emits a value whenever translations are updated, either through
    /// ``remoteFetch()`` or ``setCustomLocale(_:language:)``.
    ///
    /// - Returns: An async stream that yields whenever translations are updated
    public func onTranslationsUpdated() -> AsyncStream<()> {
        AsyncStream<()> { continuation in
            let wrapper = ContinuationWrapper<()>(continuation: continuation)

            self.onTranslationsUpdatedSubscribers.append(wrapper)

            // Handle termination
            continuation.onTermination = { [weak self] reason in
                DispatchQueue.main.async { [weak self] in
                    wrapper.markDead()
                    self?.onTranslationsUpdatedSubscribers.removeAll { !$0.isAlive }
                }
            }
        }
    }

    /// Creates a stream for observing log messages emitted by the Tolgee SDK.
    ///
    /// - Returns: An async stream of ``LogMessage`` values containing log information
    public func onLogMessage() -> AsyncStream<LogMessage> {
        logger.onLogMessage()
    }

    init(
        urlSession: URLSessionProtocol, cache: CacheProtocol,
        appVersionSignature: String?,
        bundleForLanguageDetection: Bundle
    ) {
        self.appVersionSignature = appVersionSignature
        self.fetchCdnService = FetchCdnService(urlSession: urlSession)
        self.cache = cache
        self.bundleForLanguageDetection = bundleForLanguageDetection
    }

    /// Initializes the Tolgee SDK.
    ///
    /// This method provides flexible initialization options:
    /// - **Automatic language detection** (recommended): When `language` is `nil`, automatically detects
    ///   the user's preferred language from device settings
    /// - **Manual language specification**: When `language` is provided, uses that specific language
    ///   regardless of device settings
    ///
    /// The method loads cached translations immediately if available.
    ///
    /// - Parameters:
    ///   - cdn: The base URL of the Tolgee CDN where translation files are hosted
    ///   - locale: Custom locale to use for translations and formatting (defaults to `.current`)
    ///   - language: The target language code on the Tolgee CDN (e.g., "en", "pt-BR", "cs"). Use this to override the locale's language when it differs from the CDN language code.
    ///   - namespaces: A set of namespace identifiers for organizing translations into logical groups (defaults to empty set)
    ///   - enableDebugLogs: Whether to enable debug logging (defaults to `false`)
    ///
    /// ## Usage
    /// ```swift
    /// let cdnURL = URL(string: "https://cdn.tolgee.io/your-project-id")!
    /// Tolgee.shared.initialize(cdn: cdnURL)
    /// try await Tolgee.shared.remoteFetch()
    /// ```
    public func initialize(
        cdn: URL,
        locale customLocale: Locale = .current,
        language customCdnLanguage: String? = nil,
        namespaces: Set<String> = [],
        enableDebugLogs: Bool = false
    ) {

        guard !isInitialized else {
            logger.error("Tolgee is already initialized")
            return
        }

        logger.enableDebugLogs = enableDebugLogs

        if ProcessInfo.processInfo.environment["TOLGEE_ENABLE_SWIZZLING"] == "true" {
            logger.debug("Swizzling Bundle methods (TOLGEE_ENABLE_SWIZZLING is set to true)")
            Bundle.swizzle(for: self)
        }

        let detectedCdnLanguage = try? resolveCdnLanguage(from: customLocale)

        self.language = customCdnLanguage ?? detectedCdnLanguage

        guard let language else {
            logger.error("Language must be specified for Tolgee initialization")
            return
        }

        if customLocale != .current {
            guard detectedCdnLanguage != nil else {
                logger.error(
                    "The provided locale \(customLocale.identifier) is not supported by the app localizations"
                )
                return
            }
        }

        cdnURL = cdn
        self.namespaces = namespaces

        let cachedTranslations = loadMemoryCache()
        lookupState.withLock {
            $0.translations = cachedTranslations
            $0.customLocale = customLocale == .current ? nil : customLocale
        }

        isInitialized = true
        logger.debug("Tolgee initialized with language: \(language), namespaces: \(namespaces)")
    }

    /// Fetches the latest translations from the CDN.
    ///
    /// This method explicitly fetches translations from the configured CDN URL. By default, it fetches the current
    /// language and namespaces. It will update cached translations and notify observers when
    /// the fetch completes. You can optionally specify a different language to fetch using the language parameter.
    /// If you specify a different language than the current one, the translations will be prefetched but not applied.
    ///
    /// - Parameters:
    ///   - language: An optional language code to fetch different from the current one.
    ///     If provided, translations for this language will be fetched but not applied to the current state.
    ///
    /// - Note: This method requires that Tolgee has been initialized with a CDN URL.
    ///   The method will return early if these prerequisites are not met.
    public func remoteFetch(language fetchDifferentLanguage: String? = nil) async {
        guard let cdnURL, let language, language.isEmpty == false else {
            return
        }

        let languageBeingFetched = fetchDifferentLanguage ?? language

        var cdnEtags = self.cdnEtags
        if languageBeingFetched != language {
            // Load etags from disk cache for the different language
            let loadEtagsUseCase = LoadCdnEtagsUseCase(
                language: languageBeingFetched,
                namespaces: self.namespaces,
                cdnURL: cdnURL.absoluteString,
                appVersionSignature: appVersionSignature,
                cache: self.cache
            )
            cdnEtags = await Task.detached {
                loadEtagsUseCase()
            }.value
        }

        let fetchUseCase = RemoteFetchUseCase(
            cdnURL: cdnURL,
            language: languageBeingFetched,
            namespaces: namespaces,
            appVersionSignature: appVersionSignature,
            cdnEtags: cdnEtags,
            fetchCdnService: fetchCdnService,
            cache: cache,
            logger: logger)

        do {
            let response = try await Task.detached {
                try await fetchUseCase()
            }.value

            guard self.language == languageBeingFetched else {
                logger.debug(
                    "Caching language \(languageBeingFetched) only to the disk"
                )
                return
            }

            try Task.checkCancellation()

            lookupState.withLock {
                for (table, translations) in response.translations {
                    $0.translations[table] = translations
                }
            }

            for (table, etag) in response.cdnEtags {
                self.cdnEtags[table] = etag
            }

            self.lastFetchDate = Date()

            logger.debug(
                "Successfully updated in-memory translations from CDN for language: \(languageBeingFetched)"
            )

            self.onTranslationsUpdatedSubscribers.forEach {
                $0.yield(())
            }

        } catch {
            logger.error("Failed to fetch remote translations: \(error)")
            return
        }
    }

    /// Translates a given key to a localized string with optional format arguments.
    ///
    /// This method first attempts to find the translation in the loaded Tolgee translations,
    /// including support for ICU plural forms and format specifiers. If not found, it falls
    /// back to the bundle's localized string mechanism.
    ///
    /// - Parameters:
    ///   - key: The translation key to look up
    ///   - arguments: Variable arguments to substitute into the translated string (supports format specifiers like %@, %d, etc.)
    ///   - table: The name of the strings table to search (optional, defaults to base table)
    ///   - bundle: The bundle containing the strings file (defaults to main bundle)
    ///   - locale: A custom locale to use for this specific translation (defaults to `.current`).
    ///     This parameter is primarily intended for SwiftUI previews. When set to a non-current locale,
    ///     translations from the CDN will be ignored and only bundle localizations will be used.
    ///     The locale is matched against the localizations of `bundle`; if `bundle` has none for it,
    ///     the bundle's default lookup is used, as it is without a custom locale.
    ///     Note: If a custom locale is set on the SDK level via ``setCustomLocale(_:language:)``,
    ///     it will take precedence and this parameter will be ignored.
    ///
    /// - Returns: The localized string for the given key with arguments formatted, or the fallback value
    ///
    /// ## Usage
    /// ```swift
    /// // Simple translation
    /// let greeting = tolgee.translate("hello_world")
    ///
    /// // Translation with arguments
    /// let personalGreeting = tolgee.translate("hello_name", "Alice")
    ///
    /// // Translation with plural forms
    /// let itemCount = tolgee.translate("item_count", 5)
    ///
    /// // Translation from specific table
    /// let buttonText = tolgee.translate("save_button", table: "Buttons")
    /// ```
    public func translate(
        _ key: String, _ arguments: CVarArg..., table: String? = nil, bundle: Bundle = .main,
        locale: Locale = .current
    )
        -> String
    {
        translate(key, arguments: arguments, table: table, bundle: bundle, locale: locale)
    }

    /// Translates a ``TolgeeKey``, usually one generated by `TolgeeKeysPlugin`.
    ///
    /// Works the same as ``translate(_:_:table:bundle:locale:)`` with the key's table, arguments and bundle.
    public func translate(_ key: TolgeeKey, locale: Locale = .current) -> String {
        translate(key.key, arguments: key.arguments, table: key.table, bundle: key.bundle, locale: locale)
    }

    func translate(
        _ key: String, arguments: [CVarArg], table: String?, bundle: Bundle, locale providedLocale: Locale
    ) -> String {
        let (translations, customLocale) = lookupState.withLock { ($0.translations, $0.customLocale) }

        if providedLocale != .current && customLocale != nil {
            logger.error(
                "Both a custom locale is set on Tolgee and a different locale is provided in the translate() method. The custom locale on Tolgee will take precedence."
            )
        }

        let locale = customLocale ?? providedLocale
        var canUseDataFromCdn = true

        // Setting ccustom locale on SDK lavel overrides provided locale in method param
        if customLocale == nil && providedLocale != .current {
            canUseDataFromCdn = false
        }

        // First try to get translation from loaded translations
        if let translationEntry = translations[table ?? ""]?[key], canUseDataFromCdn {
            switch translationEntry {
            case .simple(let string):
                // If we have arguments, try to format the string
                if !arguments.isEmpty {
                    return String(format: string, locale: locale, arguments: arguments)
                }
                return string
            case .plural(let variants):
                let pluralRules = PluralRules(for: locale)
                if let number = arguments.compactMap({ $0 as? NSNumber }).first {
                    switch pluralRules.category(for: number.doubleValue) {
                    case .zero:
                        if let string = variants.zero {
                            return String(format: string, locale: locale, arguments: arguments)
                        }
                    case .one:
                        if let string = variants.one {
                            return String(format: string, locale: locale, arguments: arguments)
                        }
                    case .two:
                        if let string = variants.two {
                            return String(format: string, locale: locale, arguments: arguments)
                        }
                    case .few:
                        if let string = variants.few {
                            return String(format: string, locale: locale, arguments: arguments)
                        }
                    case .many:
                        if let string = variants.many {
                            return String(format: string, locale: locale, arguments: arguments)
                        }
                    case .other:
                        if let string = variants.other {
                            return String(format: string, locale: locale, arguments: arguments)
                        }
                    }
                }
            }
        }

        // Fallback to bundle.localizedString

        // A locale other than the system one, whether set on the SDK or passed to this method, is
        // matched against the localizations of the bundle the string is read from, not of the app.
        // A package or a framework has its own set of localizations, and may name the same one
        // differently (e.g. "pt" next to the app's "pt-BR"). When the bundle has none for the locale,
        // its own default lookup is used, which is also what happens without a custom locale.
        var bundle = bundle
        if locale != .current {
            if let localizedBundle = bundleRepository.localizedBundle(for: locale, in: bundle) {
                bundle = localizedBundle
            } else {
                logger.error(
                    "No localization bundle found for locale \(locale.identifier) in bundle \(bundle.bundlePath)"
                )
            }
        }

        // !!! when swizzling is enabled, we use the original method to avoid infinite recursion
        let localizedString = bundle.originalLocalizedString(forKey: key, value: nil, table: table)

        // If we have arguments, try to format the string
        if !arguments.isEmpty {
            return String(format: localizedString, locale: locale, arguments: arguments)
        }

        return localizedString
    }

    /// The lookup behind the swizzled `Bundle.localizedString(forKey:value:table:)`.
    ///
    /// Frameworks call that method on their own threads, at times while holding a lock the main
    /// thread is waiting for. So this never waits for the main thread, and reads only what is
    /// behind a lock. It returns what ``translate(_:_:table:bundle:locale:)`` returns for a call
    /// without arguments.
    nonisolated func localizedString(
        forKey key: String, value: String?, table: String?, bundle: Bundle
    ) -> String {
        let (translations, customLocale) = lookupState.withLock { ($0.translations, $0.customLocale) }

        // A plural entry needs a number to pick a variant, so only a simple one is used here.
        if case .simple(let string) = translations[table ?? ""]?[key] {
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

    /// Clears all cached translations and ETag data.
    ///
    /// This method removes all cached files from the local cache,
    /// forcing fresh downloads on the next `remoteFetch()` call.
    ///
    /// - Throws: An error if the cache clearing operation fails.
    public func clearCaches() throws {
        lastFetchDate = nil
        lookupState.withLock { $0.translations.removeAll() }
        cdnEtags.removeAll()
        try cache.clearAll()
        logger.debug("Successfully cleared all cached translations and ETag data")
    }

    /// Sets a custom locale for translations and formatting.
    ///
    /// This method allows you to override the system locale with a custom locale for
    /// translations, plural rules, and string formatting.
    ///
    /// When the language changes,
    /// you should call ``remoteFetch()`` to fetch translations for the new language.
    ///
    /// - Parameters:
    ///   - locale: The locale to use for translations and formatting. Pass `Locale.current`
    ///     to reset to the system locale.
    ///   - language: Optional language code on the Tolgee CDN (e.g., "en", "es", "cs"). If `nil`, the language
    ///     is extracted from the locale. Use this to override the locale's language when it differs from the CDN language code.
    ///
    /// - Throws: ``TolgeeError.sdkNotInitialized`` if the SDK has not been initialized,
    ///   or ``TolgeeError.unsupportedLocale`` if the locale is not supported by the app localizations.
    ///
    /// - Note: The SDK must be initialized before calling this method. If the locale
    ///   is already set to the requested value, no action is taken.
    ///
    /// - Important: When the language changes, call ``remoteFetch()`` to fetch
    ///   translations for the new language from the CDN.
    public func setCustomLocale(_ locale: Locale, language cdnLanguage: String? = nil) throws {
        guard isInitialized else {
            logger.error("Tolgee must be initialized before setting a custom locale")
            throw TolgeeError.sdkNotInitialized
        }

        let needsLanguageChange: Bool
        let didUpdateLocale: Bool
        var newCustomLocale = self.customLocale

        if locale == self.customLocale || (locale == .current && self.customLocale == nil) {
            if cdnLanguage != self.language {
                self.language = cdnLanguage
                needsLanguageChange = true
            } else {
                needsLanguageChange = false
            }
            didUpdateLocale = false
        } else {

            // Resolved even when `cdnLanguage` is given, as it is what rejects an unsupported locale.
            let detectedCdnLanguage = try resolveCdnLanguage(from: locale)

            let newCdnLanguage = cdnLanguage ?? detectedCdnLanguage

            needsLanguageChange = newCdnLanguage != self.language

            self.language = newCdnLanguage
            newCustomLocale = locale == .current ? nil : locale
            didUpdateLocale = true
        }

        if needsLanguageChange {
            lastFetchDate = nil
            cdnEtags.removeAll()
            let cachedTranslations = loadMemoryCache()
            lookupState.withLock {
                $0.translations = cachedTranslations
                $0.customLocale = newCustomLocale
            }

            onTranslationsUpdatedSubscribers.forEach {
                $0.yield(())
            }
        } else if didUpdateLocale {
            lookupState.withLock { $0.customLocale = newCustomLocale }

            onTranslationsUpdatedSubscribers.forEach {
                $0.yield(())
            }
        } else {
            logger.debug("Custom locale is already set to \(locale.identifier), no changes made")
            return
        }

        logger.debug("Set custom locale to \(locale.identifier)")
    }

    /// Loads the cached translations of the current language, and their ETags.
    ///
    /// The translations are returned, for the caller to apply together with the rest of its update.
    private func loadMemoryCache() -> [String: [String: TranslationEntry]] {
        var cachedTranslations: [String: [String: TranslationEntry]] = [:]

        guard let language else {
            logger.error("Language must be specified to load memory cache")
            return cachedTranslations
        }

        guard let cdn = cdnURL else {
            logger.error("CDN URL must be specified to load memory cache")
            return cachedTranslations
        }

        // Clear old cache files for base namespace
        cache.clearOldCache(
            descriptor: CacheDescriptor(
                language: language, appVersionSignature: appVersionSignature,
                cdn: cdn.absoluteString))

        // Clear old cache files for all namespaces
        for namespace in namespaces {
            cache.clearOldCache(
                descriptor: CacheDescriptor(
                    language: language, namespace: namespace,
                    appVersionSignature: appVersionSignature, cdn: cdn.absoluteString))
        }

        if let data = cache.loadRecords(
            for: CacheDescriptor(
                language: language, appVersionSignature: appVersionSignature,
                cdn: cdn.absoluteString))
        {
            do {
                // Load cached translations
                let translations = try JSONParser.loadTranslations(from: data)
                cachedTranslations[""] = translations
                logger.debug(
                    "Loaded cached translations for language: \(language) and base namespace"
                )
                if let etag = cache.loadCdnEtag(for: .init(language: language, cdn: cdn.absoluteString)) {
                    cdnEtags[""] = etag
                    logger.debug(
                        "Loaded CDN ETag for language: \(language) and base namespace - ETag: \(etag)")
                }
            } catch {
                logger.error("Failed to load cached translations: \(error)")
            }
        } else {
            logger.debug("No cached translations found for language: \(language)")
        }

        for namespace in namespaces {

            if let data = cache.loadRecords(
                for: CacheDescriptor(
                    language: language, namespace: namespace,
                    appVersionSignature: appVersionSignature, cdn: cdn.absoluteString))
            {
                do {
                    // Load cached translations for each namespace
                    let translations = try JSONParser.loadTranslations(from: data)
                    cachedTranslations[namespace] = translations
                    logger.debug(
                        "Loaded cached translations for language: \(language), namespace: \(namespace)"
                    )
                    if let etag = cache.loadCdnEtag(
                        for: .init(language: language, namespace: namespace, cdn: cdn.absoluteString))
                    {
                        cdnEtags[namespace] = etag
                        logger.debug(
                            "Loaded CDN ETag for language: \(language), namespace: \(namespace) - ETag: \(etag)"
                        )
                    }
                } catch {
                    logger.error(
                        "Failed to load cached translations for namespace '\(namespace)': \(error)")
                }
            } else {
                logger.debug(
                    "No cached translations found for language: \(language), namespace: \(namespace)"
                )
            }
        }

        return cachedTranslations
    }

    /// Resolves the language to fetch from the CDN for `locale`.
    ///
    /// This is matched against `bundleForLanguageDetection`. Strings read from a bundle are matched
    /// against that bundle instead, see ``translate(_:_:table:bundle:locale:)``.
    private func resolveCdnLanguage(from locale: Locale) throws -> String {
        if let localLanguage = resolveLanguage(for: locale, in: bundleForLanguageDetection),
            doesLocaleMatchLanguage(locale, language: localLanguage)
        {
            return localLanguageToCdnLanguage(localLanguage)
        } else {
            logger.error(
                "The provided locale \(locale.identifier) is not supported by the app localizations"
            )
            throw TolgeeError.unsupportedLocale
        }
    }
}
