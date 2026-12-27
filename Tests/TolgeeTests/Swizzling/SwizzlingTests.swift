import Foundation
import Testing

@testable import Tolgee

/// Lets a test look a string up each time the SDK loads a table from the cache.
private struct ObservingCache: CacheProtocol {
    let onLoad: @Sendable (CacheDescriptor) -> Void

    func loadRecords(for descriptor: CacheDescriptor) -> Data? {
        onLoad(descriptor)
        return Data(#"{"greeting":"\#(descriptor.language)"}"#.utf8)
    }

    func saveRecords(_ data: Data, for descriptor: CacheDescriptor) {}
    func clearAll() {}
    func loadCdnEtag(for descriptor: CdnEtagDescriptor) -> String? { nil }
    func saveCdnEtag(_ descriptor: CdnEtagDescriptor, etag: String) {}
    func clearOldCache(descriptor: CacheDescriptor) {}
}

@MainActor
struct SwizzlingTests {

    private let cdn = URL(string: "https://cdn.example.com")!

    /// A framework can call the swizzled method on its own queue while the main thread waits for
    /// a lock that queue holds. Here the main thread waits for the lookups themselves, which is
    /// the same thing as far as the method is concerned: it has to return without the main
    /// thread, and with the strings `translate()` returns on it.
    @Test func lookupOffTheMainThreadMatchesTranslate() async throws {
        let context = TestContext()
        let tolgee = context.tolgee
        tolgee.initialize(cdn: cdn, locale: Locale(identifier: "en_US"))

        await context.urlSession.setMockResponse(
            for: URL(string: "https://cdn.example.com/en.json")!,
            result: .success(Data(#"{"Hello, world!": "[remote] Hello, world!"}"#.utf8)))
        await tolgee.remoteFetch()

        // One string from the CDN, one from the bundle and one that is in neither.
        let keys = ["Hello, world!", "My name is %@", "no.such.key"]

        var expected = keys.map { tolgee.translate($0, bundle: .module) }
        #expect(expected == ["[remote] Hello, world!", "[local] My name is %@", "no.such.key"])
        #expect(lookUpOffTheMainThread(keys, in: tolgee) == expected)

        // With a custom locale, the strings of the bundle come from its `.lproj`.
        try tolgee.setCustomLocale(Locale(identifier: "cs_CZ"))

        expected = keys.map { tolgee.translate($0, bundle: .module) }
        #expect(expected == ["[local] Ahoj, světe!", "[local] Jmenuji se %@", "no.such.key"])
        #expect(lookUpOffTheMainThread(keys, in: tolgee) == expected)

        // A missing key gets the default value the caller passed, as it does without swizzling.
        #expect(lookUpOffTheMainThread(["no.such.key"], value: "default", in: tolgee) == ["default"])
    }

    /// Switching the language loads one table after another. A lookup made in between has to get
    /// the previous language, not the new locale with a part of its tables.
    @Test func lookupDuringALanguageSwitchSeesThePreviousLanguage() throws {
        let box = Locked<TranslationStore?>(nil)
        let seen = Locked<[String]>([])
        let cache = ObservingCache { descriptor in
            guard descriptor.language == "cs", let store = box.withLock({ $0 }) else { return }
            let strings = [nil, "menu"].map {
                store.localizedString(forKey: "greeting", value: nil, table: $0, bundle: .module)
            }
            seen.withLock { $0 += strings }
        }

        let tolgee = Tolgee(
            urlSession: MockURLSession(), cache: cache, appVersionSignature: nil,
            bundleForLanguageDetection: .module)
        box.withLock { $0 = tolgee.store }

        tolgee.initialize(cdn: cdn, locale: Locale(identifier: "en_US"), namespaces: ["menu"])
        #expect(tolgee.translate("greeting", table: "menu") == "en")

        try tolgee.setCustomLocale(Locale(identifier: "cs_CZ"))

        // Both tables, looked up while each of the two was being loaded.
        #expect(seen.withLock({ $0 }) == ["en", "en", "en", "en"])
        #expect(tolgee.translate("greeting", table: "menu") == "cs")
    }

    /// Looks the keys up in the test bundle off the main thread, while the main thread waits.
    ///
    /// Synchronous, so that nothing else runs on the main actor while the method is swizzled.
    /// Returns nil when the lookups don't finish, which is what waiting for the main thread
    /// looks like from here.
    private func lookUpOffTheMainThread(
        _ keys: [String], value: String? = nil, in tolgee: Tolgee
    ) -> [String]? {
        Bundle.swizzle(for: tolgee.store)
        defer { Bundle.unswizzle() }

        let result = Locked<[String]?>(nil)
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            let strings = keys.map {
                Bundle.module.localizedString(forKey: $0, value: value, table: nil)
            }
            result.withLock { $0 = strings }
            done.signal()
        }

        _ = done.wait(timeout: .now() + 5)
        return result.withLock { $0 }
    }
}
