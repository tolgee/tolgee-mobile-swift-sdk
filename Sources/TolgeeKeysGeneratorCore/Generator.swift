import Foundation

/// Problems that stop generation, one per line. They are all collected before the error is thrown, so a tool can
/// show every one of them in one run, the way Xcode's own symbol generator does.
public struct GeneratorError: Error, CustomStringConvertible {
    public let problems: [String]

    public init(_ problems: [String]) {
        self.problems = problems
    }

    public var description: String { problems.joined(separator: "\n") }
}

public struct GeneratedKeys {
    public var code: String
    /// Keys that got no member, with the reason.
    public var warnings: [String]
    /// Keys that deliberately get no member because Tolgee can't serve them, with the reason. Unlike `warnings`,
    /// there is nothing to fix in the catalog.
    public var notes: [String]
}

private struct Catalog: Decodable {
    let sourceLanguage: String
    let strings: [String: Entry]

    struct Entry: Decodable {
        let comment: String?
        let localizations: [String: Localization]?
        /// Xcode's per-string opt-out of symbol generation (`"generatesSymbol" : false`). The same switch
        /// excludes the key here, so one edit in the catalog editor settles a key for both generators.
        let generatesSymbol: Bool?
        /// `"manual"` for a key added by hand in the catalog editor. A key Xcode extracted from code has
        /// another value or none.
        let extractionState: String?

        /// Added by hand, which is the only kind of key Xcode's own symbol generator looks at.
        var isManual: Bool { extractionState == "manual" }
    }

    struct Localization: Decodable {
        let stringUnit: StringUnit?
        let variations: Variations?
        let substitutions: [String: Substitution]?
    }

    struct StringUnit: Decodable {
        let value: String?
    }

    struct Variations: Decodable {
        let plural: [String: Localization]?
        let device: [String: Localization]?
        /// Texts for different presentation widths, keyed by the width ("20", "50"). Catalogs migrated from a
        /// `.stringsdict` with `NSStringVariableWidthRuleType` have them.
        let width: [String: Localization]?
    }

    struct Substitution: Decodable {
        let argNum: Int?
        let formatSpecifier: String
    }
}

private struct UnsupportedKey: Error {
    let reason: String
}

/// A key the CDN can't serve. It gets no member, so the limitation isn't hidden behind a typed call that
/// looks like every other one but never updates over the air.
private struct UnservableKey: Error {
    let reason: String
}

/// Names Swift doesn't accept for a nested type. `Type` and `Protocol` are metatype syntax (`TolgeeKey.Type`)
/// and stay unusable even in backticks; `Self` and `Any` are keywords. A table with such a name is nested
/// under the name with `Table` appended, so its keys still get members.
private let reservedTypeNames: Set = ["Type", "Protocol", "Self", "Any"]

private let optOut = "set \"generatesSymbol\" : false on it in the catalog"

/// Generates a `TolgeeKey` member for every key in a String Catalog.
///
/// Parameter types come from the format specifiers of all texts of the key (every language, plural form, device
/// variation and width variation). A key without any localization uses the key as its text.
///
/// Generation fails where Xcode's own symbol generator fails, and only there: a manually added key that can't be
/// named at all, or manually added keys that would all get the same member. Every such key is collected and
/// thrown together in one `GeneratorError`, so one run shows them all. Xcode's generator ignores the keys it
/// extracted from code, so the same problems in those never stop the build: an extracted key that can't be named
/// or that shares its member with another key is skipped and reported in `warnings`, and a manually added key
/// keeps the member over an extracted one.
///
/// A key with `"generatesSymbol" : false` is excluded, silently, as Xcode excludes it. Keys that can't get a safe
/// member because of their format specifiers are skipped and reported in `warnings`. Keys the CDN can't serve,
/// those with more than one plural argument, are skipped and reported in `notes`, and listed in a comment at the
/// end of the generated code.
///
/// Keys of a table other than `Localizable` are nested in an enum named after the table. A table Swift can't
/// name a nested type by (`Type`, `Protocol`, `Self`, `Any`) gets `Table` appended: `TypeTable`.
public func generateKeys(catalog data: Data, table: String) throws -> GeneratedKeys {
    let catalog = try JSONDecoder().decode(Catalog.self, from: data)
    let nested = table != "Localizable"
    let indent = nested ? "        " : "    "
    var errors: [String] = []
    var warnings: [String] = []
    var notes: [String] = []
    var members: [(key: String, name: String, types: [String], manual: Bool, code: String)] = []

    for (key, entry) in catalog.strings.sorted(by: { $0.key < $1.key }) where entry.generatesSymbol != false {
        let name = identifier(for: key)
        guard !name.isEmpty else {
            if entry.isManual {
                errors.append("Key \(literal(key)) has no letters or digits to name a member by. Rename it, or \(optOut).")
            } else {
                // `Text("\(name)")` makes Xcode extract the key "%@". Nothing is wrong with such a catalog.
                warnings.append("Key \(literal(key)) skipped: it has no letters or digits to name a member by.")
            }
            continue
        }
        let types: [String]
        do {
            types = try parameters(of: entry, key: key, sourceLanguage: catalog.sourceLanguage)
        } catch let error as UnsupportedKey {
            warnings.append("Key \(literal(key)) skipped: \(error.reason).")
            continue
        } catch let error as UnservableKey {
            notes.append(
                "Key \(literal(key)) has no member: \(error.reason). Use the string key; it is served from the app bundle only.")
            continue
        }

        var arguments = "TolgeeKey(\(literal(key))"
        if nested { arguments += ", table: \(literal(table))" }

        var member = ""
        if let comment = entry.comment, !comment.isEmpty {
            member += comment.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                .map { "\(indent)/// \(withoutControlCharacters($0))\n" }.joined()
            member += "\(indent)///\n"
        }
        member += "\(indent)/// Key \(literal(key))\n"

        if types.isEmpty {
            member += "\(indent)static var `\(name)`: TolgeeKey {\n"
            member += "\(indent)    \(arguments), bundle: tolgeeKeysBundle)\n\(indent)}\n"
        } else {
            let names = types.indices.map { "arg\($0 + 1)" }
            let signature = zip(names, types).map { "_ \($0): \($1)" }.joined(separator: ", ")
            member += "\(indent)static func `\(name)`(\(signature)) -> TolgeeKey {\n"
            member += "\(indent)    \(arguments), arguments: [\(names.joined(separator: ", "))], bundle: tolgeeKeysBundle)\n"
            member += "\(indent)}\n"
        }
        members.append((key, name, types, entry.isManual, member))
    }

    // Keys that would get the same member. Between manually added keys that is an error, as it is for Xcode's
    // generator. Xcode never looks at extracted keys, so one of those in a collision is skipped instead: a
    // sentence-style catalog commonly has both "OK" and "Ok", or "Cancel" and "Cancel.".
    var skipped: Set<String> = []
    let overloads = Dictionary(grouping: members) { "\($0.name)(\($0.types.joined(separator: ",")))" }
    for (_, group) in overloads.sorted(by: { $0.key < $1.key }) where group.count > 1 {
        let manual = group.filter(\.manual)
        if manual.count > 1 {
            let keys = manual.map { literal($0.key) }.joined(separator: ", ")
            errors.append(
                "Keys \(keys) would all generate `\(group[0].name)`. Rename all but one of them, or "
                    + "set \"generatesSymbol\" : false on the ones that need no member.")
            continue
        }
        for member in group where !member.manual {
            let reason: String
            if let kept = manual.first {
                reason = "which the manually added \(literal(kept.key)) keeps"
            } else {
                let others = group.filter { $0.key != member.key }.map { literal($0.key) }.joined(separator: ", ")
                reason = "the same member as \(others)"
            }
            warnings.append("Key \(literal(member.key)) skipped: it would generate `\(member.name)`, \(reason).")
            skipped.insert(member.key)
        }
    }
    guard errors.isEmpty else { throw GeneratorError(errors) }
    let code = members.filter { !skipped.contains($0.key) }.map(\.code).joined(separator: "\n")

    var body = code
    if nested {
        var typeName = identifier(for: table)
        guard !typeName.isEmpty else {
            throw GeneratorError(["\(table).xcstrings: the table name can't be turned into a Swift name."])
        }
        if typeName.first != "_" { typeName = typeName.prefix(1).uppercased() + typeName.dropFirst() }
        var documentation = ""
        if reservedTypeNames.contains(typeName) {
            documentation = "    /// Keys of the \(literal(table)) table. Swift can't nest a type named `\(typeName)`, "
                + "so it is `\(typeName)Table` here.\n"
            typeName += "Table"
        }
        body = "\(documentation)    enum \(typeName) {\n\(code)    }\n"
    }

    var footer = ""
    if !notes.isEmpty {
        footer = "\n\n// Keys without a member, served from the app bundle only:\n"
            + notes.map { "// \($0)" }.joined(separator: "\n")
    }

    return GeneratedKeys(
        code: """
            // Generated by TolgeeKeysPlugin from \(table).xcstrings. Do not edit.

            import Foundation
            import Tolgee

            #if SWIFT_PACKAGE
                private let tolgeeKeysBundle = Bundle.module
            #else
                private final class TolgeeKeysBundleToken {}
                private let tolgeeKeysBundle = Bundle(for: TolgeeKeysBundleToken.self)
            #endif

            extension TolgeeKey {
            \(body)}\(footer)

            """,
        warnings: warnings, notes: notes)
}

private func parameters(of entry: Catalog.Entry, key: String, sourceLanguage: String) throws -> [String] {
    // In the order of the languages, so a key with several problems is reported for the same one in every build.
    var allTexts = (entry.localizations ?? [:]).sorted(by: { $0.key < $1.key })
        .flatMap { texts(of: $0.value, substitutions: [:]) }
    if entry.localizations?[sourceLanguage] == nil {
        allTexts.append((key, [:]))
    }

    var types: [Int: String] = [:]
    var lonePercent: String?
    for (text, substitutions) in allTexts {
        let parsed = try parameters(in: text, substitutions: substitutions)
        lonePercent = lonePercent ?? parsed.lonePercent
        for (position, type) in parsed.types {
            if let existing = types[position], existing != type {
                throw UnsupportedKey(reason: "argument \(position) is \(existing) in one text and \(type) in another")
            }
            types[position] = type
        }
    }
    guard let last = types.keys.max() else { return [] }
    // Without arguments a text is shown as it is written, so "50% off" is fine. With arguments every text of
    // the key goes through `String(format:)`, which reads a lone `%` as the start of a specifier: "3% fee for %@"
    // comes out as "3-0.000000ee for (null)", and at best the percent sign is dropped.
    if let lonePercent {
        throw UnsupportedKey(
            reason: "the % in \(lonePercent) has to be written %%, because a text with arguments reads a lone % "
                + "as a format specifier")
    }
    return try (1...last).map { position in
        guard let type = types[position] else {
            throw UnsupportedKey(reason: "no text uses argument \(position)")
        }
        return type
    }
}

private func texts(
    of localization: Catalog.Localization, substitutions inherited: [String: Catalog.Substitution]
) -> [(String, [String: Catalog.Substitution])] {
    let substitutions = inherited.merging(localization.substitutions ?? [:]) { $1 }
    var result = localization.stringUnit?.value.map { [($0, substitutions)] } ?? []
    let variations = localization.variations
    for variation in [variations?.plural, variations?.device, variations?.width] {
        for (_, nested) in (variation ?? [:]).sorted(by: { $0.key < $1.key }) {
            result += texts(of: nested, substitutions: substitutions)
        }
    }
    return result
}

/// `home.send_money` → `homeSendMoney`, `HOME_TITLE` → `homeTitle`, `My name is %@` → `myNameIs`,
/// `Don't stop` → `dontStop`.
func identifier(for key: String) -> String {
    var text = specifier.stringByReplacingMatches(
        in: key, range: NSRange(key.startIndex..., in: key), withTemplate: " ")
    // Apostrophes join the letters around them instead of splitting a word, so contractions in
    // sentence keys read naturally: `What's new` → `whatsNew`, not `whatSNew`.
    text.removeAll(where: { $0 == "'" || $0 == "\u{2019}" })
    let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    guard let first = words.first else { return "" }
    let name = lowercasingStart(of: first)
        + words.dropFirst().map { word in
            let word = word == word.uppercased() ? word.lowercased() : word
            return word.prefix(1).uppercased() + word.dropFirst()
        }.joined()
    return name.first!.isNumber ? "_" + name : name
}

/// `Hello` → `hello`, `URLPath` → `urlPath`, `HOME` → `home`.
private func lowercasingStart(of word: String) -> String {
    if word == word.uppercased() { return word.lowercased() }
    let length = max(word.prefix(while: \.isUppercase).count - 1, 1)
    return word.prefix(length).lowercased() + word.dropFirst(length)
}

private let specifier = try! NSRegularExpression(
    pattern: #"%(?:([0-9]+)\$)?(?:#@([^@]+)@|[-+#0]*(?:[0-9]+|\*)?(?:\.(?:[0-9]+|\*)?)?(hh|h|ll|l|q|L|z|t|j)?([@dDiuUxXoOcCfFeEgGaAsSp%]))"#
)

/// Swift types of the format arguments of one text, by their position, and an excerpt around the first `%` in
/// it that is plain text rather than a specifier, if there is one.
private func parameters(
    in text: String, substitutions: [String: Catalog.Substitution]
) throws -> (types: [Int: String], lonePercent: String?) {
    var types: [Int: String] = [:]
    var next = 1
    var pluralArguments: Set<String> = []
    let matches = specifier.matches(in: text, range: NSRange(text.startIndex..., in: text))
    let lonePercent = try firstLonePercent(in: text, parsed: matches.map { Range($0.range, in: text)! })
    for match in matches {
        let group = { (index: Int) in Range(match.range(at: index), in: text).map { String(text[$0]) } }
        if group(4) == "%" { continue }
        let whole = group(0)!
        if whole.contains("*") {
            throw UnsupportedKey(reason: "\(whole) takes its width or precision from an argument")
        }

        var explicitPosition = group(1)
        let type: String
        if let name = group(2) {
            guard let substitution = substitutions[name] else {
                throw UnsupportedKey(reason: "substitution \(name) is missing")
            }
            pluralArguments.insert(name)
            let specifier = substitution.formatSpecifier
            type = try swiftType(conversion: String(specifier.suffix(1)), length: String(specifier.dropLast()))
            if explicitPosition == nil, let argNum = substitution.argNum { explicitPosition = String(argNum) }
        } else {
            type = try swiftType(conversion: group(4)!, length: group(3) ?? "")
        }

        let position: Int
        if let explicitPosition {
            guard let explicit = Int(explicitPosition), (1...100).contains(explicit) else {
                throw UnsupportedKey(reason: "\(whole) has an invalid argument position")
            }
            position = explicit
        } else {
            position = next
            next += 1
        }
        if let existing = types[position], existing != type {
            throw UnsupportedKey(reason: "argument \(position) is \(existing) in one place and \(type) in another")
        }
        types[position] = type
    }
    if pluralArguments.count > 1 {
        throw UnservableKey(
            reason: "it has \(pluralArguments.count) plural arguments (\(pluralArguments.sorted().joined(separator: ", "))) "
                + "and the CDN delivers a single plural per key")
    }
    return (types, lonePercent)
}

/// Looks at every `%` the specifier pattern did not accept.
///
/// It is plain text when a space, punctuation, a character outside ASCII or the end of the text follows it
/// ("50% off", "Save 20%!", "50%オフ"), and when it stands in front of a number, the way Turkish writes a
/// percentage ("%50 indirim"). The first such
/// `%` is returned with a few characters around it, as a quoted excerpt: it is harmless in a key without
/// arguments and has to be refused in one with arguments, which only the caller can tell.
///
/// When a letter, another digit sequence or a specifier character follows, it is a specifier the generator
/// can't read, such as `%1$1$ld`, and this throws. Foundation reads such a sequence in its own way, so a
/// member generated from the readable specifiers alone would silently take the wrong parameters.
private func firstLonePercent(in text: String, parsed: [Range<String.Index>]) throws -> String? {
    var lonePercent: String?
    for index in text.indices where text[index] == "%" && !parsed.contains(where: { $0.contains(index) }) {
        let next = text.index(after: index)
        guard next < text.endIndex, text[next].isASCII,
            text[next].isLetter || text[next].isNumber || "$.-+#".contains(text[next]), !isPercentage(text[next...])
        else {
            lonePercent = lonePercent ?? excerpt(of: text, around: index)
            continue
        }
        var sequence = String(
            text[index...].prefix(while: { $0.isASCII && ($0.isLetter || $0.isNumber || "%$.-+#@".contains($0)) }).prefix(12))
        while let last = sequence.last, ".-+#$".contains(last) { sequence.removeLast() }
        throw UnsupportedKey(reason: "\(sequence) can't be read as a format specifier")
    }
    return lonePercent
}

/// Whether the text after a `%` is the number of a percentage written sign first: digits, with an optional
/// decimal part, followed by the end of the text, a space or punctuation ("50 indirim", "12,5'ten fazla",
/// "50."). `1$1$ld` and `50k` are not: a `$` or a letter right after the digits belongs to a specifier.
private func isPercentage(_ rest: Substring) -> Bool {
    let digits = rest.prefix(while: \.isNumber)
    guard !digits.isEmpty else { return false }
    var rest = rest.dropFirst(digits.count)
    if let separator = rest.first, ".,".contains(separator), rest.dropFirst().first?.isNumber == true {
        rest = rest.dropFirst().drop(while: \.isNumber)
    }
    guard let following = rest.first else { return true }
    return !following.isLetter && !following.isNumber && !"$@#*".contains(following)
}

/// The text around `index` as a quoted literal, cut to ten characters on each side: `"A 3% fee appli…"`.
private func excerpt(of text: String, around index: String.Index) -> String {
    let start = text.index(index, offsetBy: -10, limitedBy: text.startIndex) ?? text.startIndex
    let end = text.index(index, offsetBy: 11, limitedBy: text.endIndex) ?? text.endIndex
    return literal((start > text.startIndex ? "…" : "") + text[start..<end] + (end < text.endIndex ? "…" : ""))
}

/// Integer specifiers map to `Int` / `UInt` whatever their length modifier. `%d` is very common in
/// catalogs migrated from `.strings`, and `Int32` would force `Int32(count)` at every call site and
/// make a key unusable as soon as one language writes `%d` where another writes `%lld`. On Apple's
/// 64-bit platforms `String(format:)` reads the low 32 bits of an `Int` for `%d`, which is exactly
/// what string keys do today.
private func swiftType(conversion: String, length: String) throws -> String {
    switch conversion {
    case "@": return "String"
    case "f", "F", "e", "E", "g", "G", "a", "A": return "Double"
    case "d", "i", "D": return "Int"
    case "u", "x", "X", "o", "U", "O": return "UInt"
    case "c": return "Int32"
    case "C": return "UInt16"
    default: throw UnsupportedKey(reason: "%\(conversion) can't be passed safely from Swift, use %@ instead")
    }
}

private func literal(_ string: String) -> String {
    var result = "\""
    for scalar in string.unicodeScalars {
        switch scalar {
        case "\\": result += "\\\\"
        case "\"": result += "\\\""
        case "\n": result += "\\n"
        case "\r": result += "\\r"
        case "\t": result += "\\t"
        case _ where [.control, .lineSeparator, .paragraphSeparator].contains(scalar.properties.generalCategory):
            result += "\\u{\(String(scalar.value, radix: 16))}"
        default: result.unicodeScalars.append(scalar)
        }
    }
    return result + "\""
}

private func withoutControlCharacters(_ line: Substring) -> String {
    String(String.UnicodeScalarView(line.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : $0 }))
}
