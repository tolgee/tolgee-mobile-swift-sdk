import Foundation
import Testing

@testable import Tolgee

@MainActor
struct SwizzlingThreadTests {

    /// A framework can call the hook on its own queue while the main thread waits for a lock
    /// that queue holds. Here the main thread waits for the lookup itself, which is the same
    /// thing as far as the hook is concerned: it has to return without the main thread.
    @Test func lookupOffTheMainThreadDoesNotWaitForIt() async {
        let (finished, lookup) = lookUpOffTheMainThreadWhileItWaits()

        #expect(finished)
        #expect(await lookup.value == ["[local] Hello, world!", "default"])
    }

    /// Synchronous, so that nothing else runs on the main actor while the method is swizzled.
    private func lookUpOffTheMainThreadWhileItWaits() -> (finished: Bool, lookup: Task<[String], Never>) {
        Bundle.swizzle()
        defer { Bundle.unswizzle() }

        let done = DispatchSemaphore(value: 0)
        let lookup = Task.detached {
            defer { done.signal() }
            return [
                Bundle.module.localizedString(forKey: "Hello, world!", value: nil, table: nil),
                Bundle.module.localizedString(forKey: "no.such.key", value: "default", table: nil),
            ]
        }

        // A hook that waits for the main thread times out here instead of hanging the run.
        return (done.wait(timeout: .now() + 5) == .success, lookup)
    }
}
