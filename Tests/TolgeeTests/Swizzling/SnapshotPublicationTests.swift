import Foundation
import Testing

@testable import Tolgee

private struct ObservingCache: CacheProtocol {
    let onLoad: @Sendable (CacheDescriptor) -> Void

    func loadRecords(for descriptor: CacheDescriptor) -> Data? {
        onLoad(descriptor)
        return Data(#"{"greeting":"\#(descriptor.language)"}"#.utf8)
    }

    func saveRecords(_ data: Data, for descriptor: CacheDescriptor) {}
    func clearAll() throws { throw CocoaError(.fileWriteNoPermission) }
    func loadCdnEtag(for descriptor: CdnEtagDescriptor) -> String? { nil }
    func saveCdnEtag(_ descriptor: CdnEtagDescriptor, etag: String) {}
    func clearOldCache(descriptor: CacheDescriptor) {}
}

@MainActor
struct SnapshotPublicationTests {
    @Test func keepsPreviousSnapshotUntilAllTablesAreLoaded() throws {
        let store = TranslationSnapshotStore()
        let english = Locale(identifier: "en_US")
        let czech = Locale(identifier: "cs_CZ")
        let cache = ObservingCache { descriptor in
            // The base table has already been loaded when the SDK asks for the menu table.
            guard descriptor.namespace == "menu" else { return }
            let snapshot = store.current()
            if descriptor.language == "en" {
                #expect(snapshot.translations.isEmpty)
                #expect(snapshot.customLocalLanguage == nil)
            } else {
                #expect(snapshot.translations[""]?["greeting"] == .simple("en"))
                #expect(snapshot.translations["menu"]?["greeting"] == .simple("en"))
                #expect(snapshot.customLocalLanguage == (english == .current ? nil : "en"))
            }
        }
        let tolgee = Tolgee(
            urlSession: MockURLSession(), cache: cache, appVersionSignature: nil,
            bundleForLanguageDetection: .module, snapshotStore: store)
        tolgee.initialize(cdn: URL(string: "https://cdn.example.com")!, locale: english, namespaces: ["menu"])
        try tolgee.setCustomLocale(czech)

        let snapshot = store.current()
        #expect(snapshot.translations[""]?["greeting"] == .simple("cs"))
        #expect(snapshot.translations["menu"]?["greeting"] == .simple("cs"))
        #expect(snapshot.customLocalLanguage == (czech == .current ? nil : "cs"))
    }

    @Test func clearsPublishedTranslationsEvenIfDiskClearThrows() {
        let tolgee = Tolgee(
            urlSession: MockURLSession(), cache: ObservingCache { _ in }, appVersionSignature: nil,
            bundleForLanguageDetection: .module)
        tolgee.initialize(cdn: URL(string: "https://cdn.example.com")!, locale: Locale(identifier: "en_US"))
        #expect(tolgee.snapshotStore.current().translations[""]?["greeting"] == .simple("en"))
        #expect(throws: CocoaError.self) { try tolgee.clearCaches() }
        #expect(tolgee.snapshotStore.current().translations.isEmpty)
    }
}
