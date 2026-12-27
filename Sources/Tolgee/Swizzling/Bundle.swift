import Foundation

// MARK: - Extension for Bundle method swizzling.
extension Bundle {
    @MainActor
    static var original: Method!

    @MainActor
    static var swizzled: Method!

    /// What the swizzled method needs while it is in place: where to look strings up, and the
    /// implementation it replaced. Behind a lock, as the method runs on whichever thread asks.
    private static let swizzling = Locked<(store: TranslationStore, originalImplementation: IMP)?>(nil)

    @objc func swizzled_LocalizedString(
        forKey key: String, value: String?, table tableName: String?
    ) -> String {
        // Never wait for the main thread here. Frameworks localize strings on their own queues
        // while holding locks the main thread may need, and waiting for it deadlocks the app.
        guard let store = Bundle.swizzling.withLock({ $0?.store }) else {
            // Unswizzled since this call started, so the selector reaches the original again.
            return localizedString(forKey: key, value: value, table: tableName)
        }

        return store.localizedString(forKey: key, value: value, table: tableName, bundle: self)
    }

    @MainActor
    class func swizzle(for store: TranslationStore) {
        original = class_getInstanceMethod(
            self, #selector(Bundle.localizedString(forKey:value:table:)))!
        swizzled = class_getInstanceMethod(
            self, #selector(Bundle.swizzled_LocalizedString(forKey:value:table:)))!

        // Store the original implementation before swizzling
        let originalImplementation = method_getImplementation(original)
        swizzling.withLock {
            $0 = (store: store, originalImplementation: originalImplementation)
        }

        method_exchangeImplementations(original, swizzled)
    }

    @MainActor
    class func unswizzle() {
        guard original != nil && swizzled != nil else { return }
        method_exchangeImplementations(swizzled, original)
        swizzled = nil
        original = nil
        swizzling.withLock { $0 = nil }
    }

    func originalLocalizedString(
        forKey key: String, value: String? = nil, table tableName: String? = nil
    ) -> String {
        if let originalImp = Bundle.swizzling.withLock({ $0?.originalImplementation }) {
            // Call the original implementation directly using the stored function pointer
            typealias OriginalFunction = @convention(c) (
                AnyObject, Selector, NSString, NSString?, NSString?
            ) -> NSString
            let originalFunc = unsafeBitCast(originalImp, to: OriginalFunction.self)
            return originalFunc(
                self,
                #selector(Bundle.localizedString(forKey:value:table:)),
                key as NSString,
                value as NSString?,
                tableName as NSString?
            ).description
        } else {
            // If not swizzled, call the normal method
            return localizedString(forKey: key, value: value, table: tableName)
        }
    }
}
