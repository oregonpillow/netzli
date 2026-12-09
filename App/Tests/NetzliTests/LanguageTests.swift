import Foundation
import InternetBoxKit
import Testing

@testable import Netzli

/// 01 › *Accessibility and languages*: the app, and InternetBoxKit's messages, in German, French and Italian.
/// `tools/check-strings.py` checks the catalogs; these check what the build makes of them.
@Suite("Languages")
struct LanguageTests {
    static let languages = ["de", "fr", "it"]

    /// The app's strings in one language, or InternetBoxKit's, from its resource bundle in the app.
    static func strings(_ language: String, kit: Bool = false) throws -> Bundle {
        let base =
            kit
            ? try #require(
                Bundle.main.url(forResource: "InternetBoxKit_InternetBoxKit", withExtension: "bundle").flatMap(
                    Bundle.init(url:)))
            : Bundle.main
        return try #require(base.url(forResource: language, withExtension: "lproj").flatMap(Bundle.init(url:)))
    }

    /// The questions come from `FunctionCatalog` at run time, so the build doesn't find them: they're in the catalog
    /// by hand.
    @Test("Every question before a change is translated", arguments: languages)
    func questions(language: String) throws {
        let strings = try Self.strings(language)
        let questions = FunctionCatalog.functions.compactMap(\.question)
        #expect(questions.count >= 12)
        for question in questions {
            #expect(strings.localizedString(forKey: question, value: nil, table: nil) != question, "\(question)")
        }
    }

    @Test("InternetBoxKit's messages are translated", arguments: languages)
    func messages(language: String) throws {
        let strings = try Self.strings(language, kit: true)
        let message = "The router refused the password."
        #expect(strings.localizedString(forKey: message, value: nil, table: nil) != message)
    }

    /// The Home tab and the suggested router name are both "Home" in English, but separate strings, as other languages
    /// may want different words for them (08, 2026-12-09).
    @Test("The suggested router name is translated", arguments: languages)
    func routerName(language: String) throws {
        let strings = try Self.strings(language)
        let name = strings.localizedString(forKey: "router.defaultName", value: "Home", table: nil)
        #expect(name != "Home")
    }
}
