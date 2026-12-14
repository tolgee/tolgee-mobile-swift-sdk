import Foundation
import Testing

@testable import Tolgee

private extension TranslationSnapshotStore {
    func translate(_ key: String, table: String?, bundle: Bundle) -> String {
        translate(key, table: table, bundle: bundle) {
            $0.localizedString(forKey: key, value: nil, table: table)
        }
    }
}

private final class OverridingBundle: Bundle, @unchecked Sendable {
    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        "override: " + key
    }
}

private final class ResultBox<T>: @unchecked Sendable {
    var value: T?
}

/// Runs `body` on a background thread while the main thread is blocked waiting for it.
///
/// If `body` needed the main thread (e.g. `DispatchQueue.main.sync`), it would deadlock;
/// the timeout turns that into a test failure (`nil`) instead of a hung test run.
@MainActor
private func runOffMainWhileMainIsBlocked<T: Sendable>(
    timeout: TimeInterval = 5, _ body: @escaping @Sendable () -> T
) -> T? {
    let box = ResultBox<T>()
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
        box.value = body()
        done.signal()
    }
    thread.start()
    guard done.wait(timeout: .now() + timeout) == .success else { return nil }
    return box.value
}

@MainActor
struct TranslationSnapshotTests {

    let remoteJSON = """
        {
          "Hello, world!": "[remote] Hello, world!",
          "I have %lld apples": {
            "variations": { "plural": { "one": "[remote] apple", "other": "[remote] apples" } }
          }
        }
        """

    @Test func testOffMainLookupDoesNotNeedTheMainThread() async throws {
        let context = TestContext()
        let tolgee = context.tolgee
        tolgee.initialize(
            cdn: URL(string: "https://cdn.example.com")!, locale: Locale(identifier: "en_US"))

        await context.urlSession.setMockResponse(
            for: URL(string: "https://cdn.example.com/en.json")!,
            result: .success(Data(remoteJSON.utf8)))
        await tolgee.remoteFetch()

        let store = tolgee.snapshotStore
        let result = runOffMainWhileMainIsBlocked {
            store.translate("Hello, world!", table: nil, bundle: .module)
        }

        #expect(result == "[remote] Hello, world!")
        #expect(result == tolgee.translate("Hello, world!", bundle: .module))
    }

    @Test func testMainThreadLookupMatchesTranslate() async throws {
        let context = TestContext()
        let tolgee = context.tolgee
        tolgee.initialize(
            cdn: URL(string: "https://cdn.example.com")!, locale: Locale(identifier: "en_US"))

        let store = tolgee.snapshotStore
        #expect(store.translate("Hello, world!", table: nil, bundle: .module) == "[local] Hello, world!")

        await context.urlSession.setMockResponse(
            for: URL(string: "https://cdn.example.com/en.json")!,
            result: .success(Data(remoteJSON.utf8)))
        await tolgee.remoteFetch()

        #expect(store.translate("Hello, world!", table: nil, bundle: .module) == "[remote] Hello, world!")
        #expect(
            store.translate("Hello, world!", table: nil, bundle: .module)
                == tolgee.translate("Hello, world!", bundle: .module))
    }

    @Test func testOffMainLookupFallsBackToBundle() async throws {
        let context = TestContext()
        let tolgee = context.tolgee
        tolgee.initialize(
            cdn: URL(string: "https://cdn.example.com")!, locale: Locale(identifier: "en_US"))

        let store = tolgee.snapshotStore
        let result = runOffMainWhileMainIsBlocked {
            store.translate("Hello, world!", table: nil, bundle: .module)
        }

        #expect(result == "[local] Hello, world!")
    }

    @Test func testOffMainLookupUsesCustomLocaleBundle() async throws {
        let context = TestContext()
        let tolgee = context.tolgee
        tolgee.initialize(
            cdn: URL(string: "https://cdn.example.com")!, locale: Locale(identifier: "cs_CZ"))

        let store = tolgee.snapshotStore
        let result = runOffMainWhileMainIsBlocked {
            store.translate("Hello, world!", table: nil, bundle: .module)
        }

        #expect(result == "[local] Ahoj, světe!")
        #expect(result == tolgee.translate("Hello, world!", bundle: .module))
    }

    @Test func testPluralEntryWithoutArgumentsMatchesMainThread() async throws {
        let context = TestContext()
        let tolgee = context.tolgee
        tolgee.initialize(
            cdn: URL(string: "https://cdn.example.com")!, locale: Locale(identifier: "en_US"))

        await context.urlSession.setMockResponse(
            for: URL(string: "https://cdn.example.com/en.json")!,
            result: .success(Data(remoteJSON.utf8)))
        await tolgee.remoteFetch()

        let store = tolgee.snapshotStore
        let result = runOffMainWhileMainIsBlocked {
            store.translate("I have %lld apples", table: nil, bundle: .module)
        }

        #expect(result != nil)
        #expect(result == tolgee.translate("I have %lld apples", bundle: .module))
    }

    @Test func testSnapshotFollowsClearCaches() async throws {
        let context = TestContext()
        let tolgee = context.tolgee
        tolgee.initialize(
            cdn: URL(string: "https://cdn.example.com")!, locale: Locale(identifier: "en_US"))

        await context.urlSession.setMockResponse(
            for: URL(string: "https://cdn.example.com/en.json")!,
            result: .success(Data(remoteJSON.utf8)))
        await tolgee.remoteFetch()
        #expect(tolgee.snapshotStore.current().translations[""]?.isEmpty == false)

        try tolgee.clearCaches()
        #expect(tolgee.snapshotStore.current().translations.isEmpty)

        let store = tolgee.snapshotStore
        let result = runOffMainWhileMainIsBlocked {
            store.translate("Hello, world!", table: nil, bundle: .module)
        }
        #expect(result == "[local] Hello, world!")
    }

    @Test func testSwizzledLookupWorksOnAnyThreadAndAfterUnswizzle() throws {
        let key = "tolgee.swizzle.lifecycle.test"
        let tolgee = TestContext().tolgee
        // Foundation may reuse the existing Bundle instance for a previously opened path.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bundle")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: url) }
        let overridingBundle = try #require(OverridingBundle(path: url.path))
        #expect(tolgee.translate(key, bundle: overridingBundle) == "override: " + key)

        let store = TranslationSnapshotStore.shared
        let previous = store.current()
        defer { store.publish(previous) }
        store.publish(TranslationSnapshot(translations: ["": [key: .simple("from snapshot")]]))
        do {
            Bundle.swizzle()
            defer { Bundle.unswizzle() }
            #expect(Bundle.main.localizedString(forKey: key, value: "native default", table: nil) == "from snapshot")
            let offMain = runOffMainWhileMainIsBlocked {
                Bundle.main.localizedString(forKey: key, value: "native default", table: nil)
            }
            #expect(offMain == "from snapshot")
        }

        #expect(Bundle.main.localizedString(forKey: key, value: "native default", table: nil) == "native default")
        #expect(tolgee.translate(key, bundle: overridingBundle) == "override: " + key)
    }

    @Test func testConcurrentReadsDuringUpdates() async throws {
        let context = TestContext()
        let tolgee = context.tolgee
        tolgee.initialize(
            cdn: URL(string: "https://cdn.example.com")!, locale: Locale(identifier: "en_US"))

        let store = tolgee.snapshotStore
        let readers = Task.detached {
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<8 {
                    group.addTask {
                        for _ in 0..<2_000 {
                            let value = store.translate("Hello, world!", table: nil, bundle: .module)
                            precondition(
                                value == "[local] Hello, world!" || value == "[remote] Hello, world!")
                        }
                    }
                }
            }
        }

        await context.urlSession.setMockResponse(
            for: URL(string: "https://cdn.example.com/en.json")!,
            result: .success(Data(remoteJSON.utf8)))
        for _ in 0..<20 {
            await tolgee.remoteFetch()
            try tolgee.clearCaches()
        }
        await readers.value
    }
}
