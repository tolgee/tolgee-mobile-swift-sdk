# Tolgee Mobile Swift SDK 🐁

[![Tolgee](https://img.shields.io/badge/Tolgee-f06695)](https://tolgee.io/)
![Android](https://img.shields.io/badge/iOS-Supported-green?logo=ios)
![language](https://img.shields.io/github/languages/top/tolgee/tolgee-mobile-swift-sdk)
[![github release](https://img.shields.io/github/v/release/tolgee/tolgee-mobile-swift-sdk?label=GitHub%20Release)](https://github.com/tolgee/tolgee-mobile-swift-sdk/releases/latest)
![Licence](https://img.shields.io/github/license/tolgee/tolgee-mobile-swift-sdk)
[![github stars](https://img.shields.io/github/stars/tolgee/tolgee-mobile-swift-sdk?style=social&label=Tolgee%20Mobile%20Swift%20SDK)](https://github.com/tolgee/tolgee-mobile-swift-sdk)
[![github stars](https://img.shields.io/github/stars/tolgee/tolgee-platform?style=social&label=Tolgee%20Platform)](https://github.com/tolgee/tolgee-platform)
[![Github discussions](https://img.shields.io/github/discussions/tolgee/tolgee-platform)](https://github.com/tolgee/tolgee-platform/discussions)
[![Dev.to](https://img.shields.io/badge/Dev.to-tolgee_i18n?logo=devdotto&logoColor=white)](https://dev.to/tolgee_i18n)
[![Read the Docs](https://img.shields.io/badge/Read%20the%20Docs-8CA1AF?logo=readthedocs&logoColor=fff)](https://docs.tolgee.io/)
[![Slack](https://img.shields.io/badge/Slack-4A154B?logo=slack&logoColor=fff)](https://tolg.ee/slack)
[![YouTube](https://img.shields.io/badge/YouTube-%23FF0000.svg?logo=YouTube&logoColor=white)](https://www.youtube.com/@tolgee)
[![LinkedIn](https://custom-icon-badges.demolab.com/badge/LinkedIn-0A66C2?logo=linkedin-white&logoColor=fff)](https://www.linkedin.com/company/tolgee/)
[![X](https://img.shields.io/badge/X-%23000000.svg?logo=X&logoColor=white)](https://x.com/Tolgee_i18n)

## What is Tolgee?

[Tolgee](https://tolgee.io/) is a powerful localization platform that simplifies the translation process for your applications.
This SDK provides integration for iOS and macOS projects.

## ✨ Features

- 🌍 **Remote translation loading** from Tolgee CDN with automatic updates
- 📦 **Namespace-based organization** for scalable translation management  
- 💾 **Intelligent caching** with ETag support and background synchronization
- 🔄 **Automatic fallback** to bundle-based localizations when offline
- 🎯 **Smart language detection** from device settings with manual override
- ⚡ **Modern async/await API** for Swift concurrency
- 🔧 **SwiftUI integration** with reactive updates and `TolgeeText` component
- 🔑 **Typed keys** generated from your String Catalogs, so a typo in a key or a wrong argument fails the build
- 📱 **Multi-platform support** for iOS, macOS, tvOS, and watchOS
- 🔍 **Advanced debugging** with comprehensive logging 


## Installation

> [!NOTE]
> For managing static translations (used as fallback), check out [tolgee-cli](https://github.com/tolgee/tolgee-cli).
> It provides tools for updating and syncing your static translation files.
>
> In each demo project you can find an example of `.tolgeerc` configuration file.



## 🚀 Quick Start

Here's a quick example of initializing Tolgee in an iOS application:

```swift
import Tolgee

// Initialize with your Tolgee CDN URL
let cdnURL = URL(string: "https://cdn.tolgee.io/your-project-id")!
Tolgee.shared.initialize(cdn: cdnURL)

// Fetch latest translations asynchronously
await Tolgee.shared.remoteFetch()

// Use translations throughout your app
let greeting = Tolgee.shared.translate("hello_world")
let personalGreeting = Tolgee.shared.translate("hello_name", "Alice")
```

## 📦 Installation

### Swift Package Manager

Add to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/tolgee/tolgee-mobile-swift-sdk", from: "1.0.0")
]
```

Or through Xcode:
1. File → Add Package Dependencies...
2. Enter: `https://github.com/tolgee/tolgee-mobile-swift-sdk`
3. Choose version and add to your target

## 🎯 Basic Usage

### Initialization

```swift
import Tolgee

// Set the CDN format to Apple in your Tolgee project
let cdnURL = URL(string: "https://cdn.tolgee.io/your-project-id")!
Tolgee.shared.initialize(cdn: cdnURL)
```

Refer to our SwiftUI and UIKit examples for a complete setup.

### Advanced Initialization

```swift
// Initialize with specific language and namespaces
Tolgee.shared.initialize(
    cdn: URL(string: "https://cdn.tolgee.io/your-project-id")!,
    locale: Locale(identifier: "pt_BR"), // Override the system locale
    language: "pt-BR", // Override the language name on Tolgee CDN
    namespaces: ["buttons", "errors", "onboarding"], // Organize translations
    enableDebugLogs: true // Enable detailed logging for development
)
```

### Fetch Remote Translations
You have to explicitly call the `fetch` method to fetch translations from the CDN.
```swift
await Tolgee.shared.remoteFetch()
```

### Basic Translation

```swift
// Simple string translation
let title = Tolgee.shared.translate("app_title")

// Translation with arguments
let welcomeMessage = Tolgee.shared.translate("welcome_user", "John")
let itemCount = Tolgee.shared.translate("items_count", 5)
let nameAndAge = Tolgee.shared.translate("My name is %@ and I'm %lld years old", "John", 30)
```

> [!NOTE]
> Strings with multiple pluralized parameters are currently **not supported**, for example `Tolgee.shared.translate("I have %lld apples and %lld oranges", 2, 3)`

### Typed Keys

The `TolgeeKeysPlugin` build plugin generates a member for every key in your String Catalogs, so a typo in a key name or a wrong or missing argument fails the build.

```swift
TolgeeText(.welcomeTitle)
TolgeeText(.welcomeUser("John"))
let itemCount = Tolgee.shared.translate(.itemsCount(5))
```

The [SwiftUI](Examples/TolgeeSwiftUIExample) and [UIKit](Examples/TolgeeUIKitExample) example apps both use generated keys, with the plugin applied to an Xcode app target.

Add the `TolgeeKeysPlugin` build plugin to your target. In Xcode: target → Build Phases → Run Build Tool Plug-ins. In a Swift package:

```swift
.target(
    name: "MyFeature",
    dependencies: [.product(name: "Tolgee", package: "tolgee-mobile-swift-sdk")],
    plugins: [.plugin(name: "TolgeeKeysPlugin", package: "tolgee-mobile-swift-sdk")]
)
```

Building an Xcode target with `xcodebuild` (CI, scripts) needs two things the Xcode UI takes care of. Pass `-skipPackagePluginValidation`, since a build tool plugin otherwise has to be enabled interactively in Xcode first. And pick the platform with `-destination` rather than `-sdk`: `-sdk iphonesimulator` also applies to the plugin's macOS host tool and fails with `Missing package product 'tolgee-mobile-swift-sdk_TolgeeKeysPlugin.TolgeeKeysPlugin'`.

```sh
xcodebuild -scheme MyApp -destination 'generic/platform=iOS Simulator' -skipPackagePluginValidation
```

If you wire the plugin into `project.pbxproj` with tooling rather than through the Build Phases UI: the plugin is an `XCSwiftPackageProductDependency` with `productName = "plugin:TolgeeKeysPlugin"`, referenced only from the `productRef` of a `PBXTargetDependency` in the target's `dependencies`. Listing it under the target's `packageProductDependencies` as well, where linked library products go, produces the same "Missing package product" error.

In a Swift package, the catalog must also be compiled into the package's resource bundle, or every lookup, typed or not, returns the key. Xcode's build system does that on every Xcode that supports String Catalogs. `swift build` and `swift test` do it only when SwiftPM builds with Swift Build, its default build system from Xcode 27. SwiftPM's native build system copies the `.xcstrings` file into the bundle unprocessed (the build log says `Copying <Table>.xcstrings`), and that is what `swift build` and `swift test` do in Xcode 16 and Xcode 26.

Keys from other tables than `Localizable` (for example Tolgee namespaces) are nested under the table name, so the same key can exist in more tables:

```swift
TolgeeText(.Payments.confirm)
```

Swift can't nest a type named `Type`, `Protocol`, `Self` or `Any`, so a table with one of those names gets `Table` appended: keys of `Type.xcstrings` are under `.TypeTable`.

Parameter types come from the format specifiers of all texts of the key (every language, plural form, device variation and width variation): `%@` is `String`, `%d` and `%lld` are `Int`, `%u` and `%lu` are `UInt`, `%f` is `Double`. Key names are converted to camel case (`home.send_money` becomes `homeSendMoney`). Each key remembers the bundle of its String Catalog, so keys from a Swift package or framework work without passing `bundle:`. Typed keys behave exactly like string keys, including plurals and over-the-air updates.

Generation fails where Xcode's own symbol generator fails, and only there. Xcode's generator looks at the keys you added by hand in the catalog editor (`"extractionState" : "manual"`), and for those the plugin stops the build with an error that names every offending key in one run: keys that would all get the same member (`home.title` and `home_title`) and keys with no letters or digits. Rename them, or set `"generatesSymbol" : false` on the ones that need no member. That key in the catalog JSON is Xcode's own per-string opt-out, so one edit in the catalog editor settles the key for both generators. Keys Xcode extracted from your code never stop the build. One that would share its member with another key (`OK` and `Ok`, `Cancel` and `Cancel.`) or that has no letters or digits (the `%@` of `Text("\(name)")`) is skipped with a build warning, and a key you added by hand keeps the member over an extracted one. Keys that can't get a safe member because of their format specifiers are skipped with a build warning that names the key and the reason: a `%s` specifier, a sequence that looks like a specifier but can't be read, such as `%1$1$ld`, or a lone `%` in a key that takes arguments (`A 3% fee applies to %@`), which has to be written `%%`. String keys keep working for them, though the last kind is displayed wrong either way until the catalog is fixed. In a key without arguments a percent sign is plain text wherever it stands, so `50% off`, the Turkish `%50 indirim` and the Japanese `50%オフ` all get a member. `InfoPlist.xcstrings` and `AppShortcuts.xcstrings` are not processed.

> [!NOTE]
> Since Xcode 26 every String Catalog also feeds Xcode's own symbol generator (`STRING_CATALOG_GENERATE_SYMBOLS`, on by default), which makes `LocalizedStringResource` members for the keys marked as manually added. With the plugin on the same target you get both sets of members. Set `STRING_CATALOG_GENERATE_SYMBOLS = NO` on targets that use the plugin if you only want the typed Tolgee keys.

> [!NOTE]
> Keys with more than one plural argument (several `%#@name@` substitutions in one string) get no member. The CDN delivers a single plural per key, so such a key would never update over the air, and a typed member would hide that behind a call that looks like every other one. The generator names these keys in the build log, as plain lines rather than warnings since there is nothing to fix, and in a comment at the end of the generated file. Use the string key; it is served from the app bundle.

> [!IMPORTANT]
> `translate(_:)` and `TolgeeText(_:)` now accept a `TolgeeKey` as well as a `String`. If your app declares its own `static let` String constants for keys and calls them with implicit member syntax, such as `translate(.homeTitle)`, a generated key with the same name makes that call ambiguous or resolves it to the typed key. Write the type out (`translate(String.homeTitle)`) or drop the constants in favour of the generated keys.

### 🔧 SwiftUI Integration

Tolgee works great with SwiftUI, including previewing views in different localizations using SwiftUI previews.

You can use the `TolgeeText` component which will automatically use the injected locale
```swift
import SwiftUI
import Tolgee

struct ContentView: View {
    var body: some View {
        TolgeeText("welcome_title")
    }
}

#Preview("English") {
    ContentView()
        .environment(\.locale, Locale(identifier: "en"))
}

#Preview("Czech") {
    ContentView()
        .environment(\.locale, Locale(identifier: "cs"))
}
```

or use a version of the `translate` method that accepts `locale` param.

```swift
struct ContentView: View {
    @Environment(\.locale) var locale
    
    var body: some View {
        Text(Tolgee.shared.translate("welcome_title", locale: locale))
    }
}

#Preview("English") {
    ContentView()
        .environment(\.locale, Locale(identifier: "en"))
}

#Preview("Czech") {
    ContentView()
        .environment(\.locale, Locale(identifier: "cs"))
}
```

> [!NOTE]
> The `locale` parameter in `translate(...)` methods is primarily intended for SwiftUI previews. When set to a non-current locale, translations from the CDN will be ignored and only bundle localizations will be used. If a custom locale is set on the SDK level via `initialize(...)` or `setCustomLocale(...)`, it will take precedence and the locale parameter will be ignored.

### Reactive Updates

Tolgee provides a hook to allow the consumer of the SDK to be notified about when the translation cache has been updated.

```swift
Task {
    for await _ in Tolgee.shared.onTranslationsUpdated() {
        // update your UI
    }
}
```

When using SwiftUI, `TolgeeText` will automatically update. Tolgee additionally offers a convenience utility that automatically triggers a redraw of a view when the translations cache has been updated.

```swift
struct ContentView: View {
    
    // This will automatically re-render the view when
    // the localization cache is updated from a CDN.
    @StateObject private var updater = TolgeeSwiftUIUpdater()
    
    var body: some View {
        VStack {
            TolgeeText("My name is %@ and I have %lld apples", "John", 3)
        }
    }
}
```

### Swizzling of Apple's APIs
Tolgee optionally supports swizzling of `Bundle.localizedString`, which is being used by `NSLocalizedString` function. In order to enable swizzling, set enviromental variable `TOLGEE_ENABLE_SWIZZLING=true` in your scheme settings. Refer to our UIKit example to see it in action.

Following calls will then be backed by the Tolgee SDK:
```swift
Bundle.main.localizedString(forKey: "welcome_message")
NSLocalizedString("welcome_message", comment: "")
```

> [!NOTE]
> Plural strings are currently not supported and will fall back to using the string bundled with the app.

## 🌐 Advanced Features

### Language Overwrite

You can override the default system language to display translations in a specific language. This is useful when implementing custom language switchers or when you want to force a specific language regardless of the device settings.

#### Setting Language During Initialization

You can set a custom language when initializing Tolgee:

```swift
// Override both locale and language
Tolgee.shared.initialize(
    cdn: cdnURL,
    locale: Locale(identifier: "pt_BR"), // Override the system locale
    language: "pt-BR" // Override the language name on Tolgee CDN
)

// Or just override the locale (language is extracted automatically)
Tolgee.shared.initialize(
    cdn: cdnURL,
    locale: Locale(identifier: "pt_BR")
)
```

#### Changing Language at Runtime

Use `setCustomLocale(_:language:)` to change the language dynamically:

```swift
// Set custom locale (language is extracted automatically)
try Tolgee.shared.setCustomLocale(Locale(identifier: "fr"))

// Or specify a custom language for the CDN if it differs from the locale
try Tolgee.shared.setCustomLocale(
    Locale(identifier: "pt_BR"),
    language: "pt-BR" // CDN language code
)

// Fetch translations for the new language
await Tolgee.shared.remoteFetch()
```

#### Resetting to System Language

To return to the device's system language:

```swift
try Tolgee.shared.setCustomLocale(.current)
await Tolgee.shared.remoteFetch()
```

#### Pre-fetching all available languages from the CDN

You can pre-fetch all languages supported by your app:

```swift
await withTaskGroup(of: Void.self) { group in
    for language in Bundle.main.localizations {
        group.addTask {
            await Tolgee.shared.remoteFetch(language: language)
        }
    }
}
```

### Custom Tables/Namespaces
Tolgee iOS SDK supports loading of local translations from multiple local tables by providing the `table` parameter. When using `.xcstrings` files, the names of the tables match the names of your files without the extension. You do not need to provide the table name when loading strings stored in the default `Localizable.xcstrings` file.

To have the OTA updates working properly, make sure that you have enabled namespaces for your Tolgee project and that you have created namespaces matching the names of your local tables.

```swift
// Initialize with multiple namespaces for better organization
Tolgee.shared.initialize(
    cdn: cdnURL,
    namespaces: ["common", "auth", "profile", "settings"]
)

// Use translations from specific namespaces
let commonGreeting = Tolgee.shared.translate("hello", table: "common")
// or for SwiftUI
TolgeeText("hello", table: "common")
```

### Custom Bundles

You may have your strings resources stored in a dedicated XCFramework or a Swift Package.

```swift
let bundle: Bundle = ... // access the bundle

// Use the SDK directly
let commonGreeting = Tolgee.shared.translate("hello", bundle: bundle)
// or for SwiftUI
TolgeeText("hello", bundle: bundle)
```

> [!NOTE]
> A custom locale, whether set on the SDK or passed to `translate(...)`, is matched against the localizations of the bundle the string is read from. Each bundle resolves on its own, so a package may carry a different set of localizations than the app, or name one differently (`pt` next to the app's `pt-BR`). The language fetched from the CDN is still chosen from the app's localizations.

### Log Forwarding
Tolgee allows forwarding of logs that are printed to the console by default.
You can use this feature to forward errors and other logs into your analytics.

```swift
for await logMessage in Tolgee.shared.onLogMessage() {
    // Here you can forward logs from Tolgee SDK to your analytics SDK.
}
```


## 📱 Platform Support

| Platform | Minimum Version | 
|----------|----------------|
| iOS      | 16.0+          |
| macOS    | 13.0+          |
| tvOS     | 16.0+          |
| watchOS  | 6.0+           |

## ⚙️ Requirements

- **Swift:** 6.0+
- **Xcode:** 16.0+

## 🧵 Thread-safety

Tolgee SDK is designed to be used synchronously on the main actor (except the `fetch` method). Access to the SDK from other actors generally has to be awaited.

```swift
Task.deattached {
    // notice that the call has to be awaited outside of the main actor
    let str = await Tolgee.shared.translate("key")
}
```

## 🤝 Why Choose Tolgee?

**Tolgee saves a lot of time** you would spend on localization tasks otherwise. It enables you to provide **perfectly translated software**.

### All-in-one localization solution for your iOS application 🙌
### Translation management platform 🎈
### Open-source 🔥

[Learn more on the Tolgee website →](https://tolgee.io)

## 📚 Examples & Demos

Check out our example projects:
- [SwiftUI Integration](Examples/TolgeeSwiftUIExample)
- [UIKit Integration](Examples/TolgeeUIKitExample)

Both use [typed keys](#typed-keys) generated by `TolgeeKeysPlugin`.

## 🆘 Need Help?

- 📖 [Documentation](https://docs.tolgee.io)
- 💬 [Community Slack](https://tolg.ee/slack)
- 🐛 [Report Issues](https://github.com/petrpavlik/tolgee-ios/issues)
- 💡 [Feature Requests](https://github.com/petrpavlik/tolgee-ios/discussions)

## 🏗️ Contributing

Contributions are welcome!

## 📄 License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

---

<p align="center">
  <a href="https://tolgee.io">
    <img src="https://user-images.githubusercontent.com/18496315/188628892-33fcc282-44f1-4926-8be4-d0db5a2420ca.png" alt="Tolgee" />
  </a>
</p>

<p align="center">
Made with ❤️ by the <a href="https://github.com/tolgee">Tolgee team</a>
</p>
