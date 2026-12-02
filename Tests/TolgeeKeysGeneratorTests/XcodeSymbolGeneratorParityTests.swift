import Foundation
import Testing

@testable import TolgeeKeysGeneratorCore

/// Xcode's own symbol generator for String Catalogs, `xcstringstool generate-symbols`. Xcode 26 and later have it.
enum XcodeSymbolGenerator {

  /// False where the selected Xcode has no symbol generator, so the tests below are skipped there.
  ///
  /// Read from the list of subcommands the tool prints. Asking the subcommand itself for `--help` does not
  /// tell: Xcode 16 has no `generate-symbols`, and `xcstringstool generate-symbols --help` still exits with 0.
  static let isAvailable = run(["--help"])?.output.contains("generate-symbols") == true

  /// Whether Xcode's generator accepts a catalog with these `strings`. It exits with an error for a catalog it
  /// rejects, which is what fails an Xcode build.
  static func accepts(strings: String) throws -> Bool {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("TolgeeParity-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let catalog = directory.appendingPathComponent("Localizable.xcstrings")
    try Data(json(strings: strings).utf8).write(to: catalog)

    let result = try #require(
      run(["generate-symbols", catalog.path, "--output-directory", directory.path, "--language", "swift"]))
    return result.status == 0
  }

  static func json(strings: String) -> String {
    #"{ "sourceLanguage" : "en", "strings" : { \#(strings) }, "version" : "1.0" }"#
  }

  private static func run(_ arguments: [String]) -> (status: Int32, output: String)? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    process.arguments = ["xcstringstool"] + arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do { try process.run() } catch { return nil }
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: output, as: UTF8.self))
  }
}

/// A catalog both generators are given. `manual` keys are the ones added by hand in the catalog editor, the only
/// kind Xcode's generator looks at; the others are as Xcode extracts them from code.
struct ParityCase: Sendable, CustomTestStringConvertible {
  let testDescription: String
  let strings: String

  init(_ description: String, manual: [String] = [], extracted: [String] = [], excluded: [String] = []) {
    testDescription = description
    func entry(_ key: String, _ fields: String) -> String {
      #""\#(key)" : { \#(fields) "localizations" : { "en" : { "stringUnit" : { "state" : "translated", "value" : "\#(key)" } } } }"#
    }
    strings =
      (manual.map { entry($0, #""extractionState" : "manual","#) }
      + extracted.map { entry($0, "") }
      + excluded.map { entry($0, #""extractionState" : "manual", "generatesSymbol" : false,"#) })
      .joined(separator: ", ")
  }
}

/// The plugin is meant to stop a build where Xcode's own symbol generator stops it, and only there. These tests
/// hand the same catalog to both and require the same verdict, so the rule is checked against the real tool of
/// whichever Xcode runs the tests, not against what it did when the rule was written.
struct XcodeSymbolGeneratorParityTests {

  static let cases = [
    ParityCase("no problem", manual: ["home.title", "welcome"], extracted: ["OK"]),
    ParityCase("manual keys that differ in case", manual: ["OK", "Ok"]),
    ParityCase("manual keys that differ in punctuation", manual: ["Cancel", "Cancel."]),
    ParityCase("manual keys that differ in separators", manual: ["home.title", "home_title"]),
    ParityCase("manual key without letters or digits", manual: ["!!!", "welcome"]),
    ParityCase("extracted keys that collide", extracted: ["OK", "Ok", "Cancel", "Cancel.", "home.title", "home_title"]),
    ParityCase("extracted key without letters or digits", extracted: ["%@", "%lld", "!!!"]),
    ParityCase("manual key that collides with an extracted one", manual: ["home.title"], extracted: ["home_title"]),
    ParityCase("colliding manual key with symbol generation off", manual: ["home.title"], excluded: ["home_title"]),
    ParityCase("manual key with and without arguments", manual: ["Delete", "Delete %@?"]),
  ]

  @Test(.enabled(if: XcodeSymbolGenerator.isAvailable, "the selected Xcode has no symbol generator"), arguments: cases)
  func stopsTheBuildWhereXcodeDoes(_ parityCase: ParityCase) throws {
    let xcodeAccepts = try XcodeSymbolGenerator.accepts(strings: parityCase.strings)

    let pluginAccepts: Bool
    do {
      _ = try generateKeys(
        catalog: Data(XcodeSymbolGenerator.json(strings: parityCase.strings).utf8), table: "Localizable")
      pluginAccepts = true
    } catch is GeneratorError {
      pluginAccepts = false
    }

    // Printed so a CI log shows what each Xcode version decided, also for the cases that pass.
    print("Parity [\(parityCase.testDescription)]: Xcode \(xcodeAccepts ? "accepts" : "rejects"), plugin \(pluginAccepts ? "accepts" : "rejects")")
    #expect(pluginAccepts == xcodeAccepts)
  }
}
