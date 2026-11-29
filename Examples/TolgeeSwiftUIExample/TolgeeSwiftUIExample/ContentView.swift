//
//  ContentView.swift
//  TolgeeSwiftUIExample
//
//  Created by Petr Pavlik on 11.08.2025.
//

import SwiftUI
import Tolgee

struct ContentView: View {
    
    // This will automatically re-render the view when
    // the localization cache is updated from a CDN.
    @StateObject private var updater = TolgeeSwiftUIUpdater()
    
    @Environment(\.locale) var locale
    
    var body: some View {
        VStack(spacing: 20) {
            
            HStack {
                // `.languageSwitcher` is generated from Localizable.xcstrings by TolgeeKeysPlugin,
                // so a typo in a key or a wrong argument fails the build.
                TolgeeText(.languageSwitcher)
                LanguagePicker(onLanguageChange: { language in
                    Task {
                        if let language {
                            try Tolgee.shared.setCustomLocale(Locale(identifier: language))
                        } else {
                            try Tolgee.shared.setCustomLocale(.current)
                        }
                        
                        await Tolgee.shared.remoteFetch()
                    }
                })
                .pickerStyle(.menu)
            }
            
            Divider()
            
            // Use TolgeeText instead of Text for convenience
            TolgeeText(.myNameIsAndIHaveApples("John", 3))
            
            // Use the SDK directly
            // note: the locale param is only used for SwiftUI preview purposes
            Text(Tolgee.shared.translate(.myNameIsAndIHaveApples("John", 3), locale: locale))

            // String keys keep working next to the generated ones:
            // TolgeeText("My name is %@ and I have %lld apples", "John", 3)
        }
        .padding()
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
