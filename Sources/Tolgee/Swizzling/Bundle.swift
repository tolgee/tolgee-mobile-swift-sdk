import Foundation

/// The hook can run on any thread as soon as the Objective-C method is replaced.
private final class BundleLocalizationHook: @unchecked Sendable {
    private let method = class_getInstanceMethod(
        Bundle.self, #selector(Bundle.localizedString(forKey:value:table:)))!
    private let replacement = method_getImplementation(class_getInstanceMethod(
        Bundle.self, #selector(Bundle.swizzled_LocalizedString(forKey:value:table:)))!)
    private let lock = NSLock()
    private var previous: IMP?

    // Only the main actor changes the installation. Background callers only read the IMP.
    @MainActor private(set) var isInstalled = false

    @MainActor func install() {
        guard !isInstalled else { return }
        // Publish exactly the IMP displaced by this installation before a lookup can read it.
        lock.lock()
        previous = method_setImplementation(method, replacement)
        lock.unlock()
        isInstalled = true
    }

    @MainActor func uninstall() {
        guard isInstalled else { return }
        // A later hook must be removed first to preserve its forwarding chain.
        guard method_getImplementation(method) == replacement else { return }
        method_setImplementation(method, predecessor())
        isInstalled = false
        // A thread may already have entered the hook. Keep its fallback available.
    }

    func predecessor() -> IMP {
        lock.lock()
        defer { lock.unlock() }
        return previous!
    }
}

extension Bundle {
    private static let localizationHook = BundleLocalizationHook()

    @objc fileprivate func swizzled_LocalizedString(
        forKey key: String, value: String?, table tableName: String?
    ) -> String {
        let previous = Bundle.localizationHook.predecessor()
        guard isAppBundle else {
            return callLocalizedString(previous, forKey: key, value: value, table: tableName)
        }
        // Framework callers can hold locks needed by main. Resolve the entire lookup here.
        return TranslationSnapshotStore.shared.translate(key, table: tableName, bundle: self) { bundle in
            bundle.callLocalizedString(previous, forKey: key, value: nil, table: tableName)
        }
    }

    /// Includes the main bundle, its localization and resource bundles, and embedded frameworks.
    private var isAppBundle: Bool {
        if self === Bundle.main { return true }
        let mainPath = Bundle.main.bundleURL.standardizedFileURL.path
        let path = bundleURL.standardizedFileURL.path
        return path == mainPath || path.hasPrefix(mainPath + "/")
    }

    @MainActor static func swizzle() { localizationHook.install() }
    @MainActor static func unswizzle() { localizationHook.uninstall() }

    @MainActor func originalLocalizedString(
        forKey key: String, value: String? = nil, table tableName: String? = nil
    ) -> String {
        guard Bundle.localizationHook.isInstalled else {
            return localizedString(forKey: key, value: value, table: tableName)
        }
        return callLocalizedString(
            Bundle.localizationHook.predecessor(), forKey: key, value: value, table: tableName)
    }

    private func callLocalizedString(_ imp: IMP, forKey key: String, value: String?, table: String?) -> String {
        typealias Function = @convention(c) (AnyObject, Selector, NSString, NSString?, NSString?) -> NSString
        let function = unsafeBitCast(imp, to: Function.self)
        return function(
            self, #selector(Bundle.localizedString(forKey:value:table:)), key as NSString,
            value as NSString?, table as NSString?) as String
    }
}
