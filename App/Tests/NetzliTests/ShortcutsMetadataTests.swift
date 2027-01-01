import AppIntents
import Foundation
import Testing

@testable import Netzli

/// 07 › P6.6: what Shortcuts reads from the app, in the App Intents metadata the build extracts (06 › *Actions*,
/// *Asking first, and Face ID*, *No Siri*). An action the build can't describe is left out of Shortcuts, without an
/// error, so these check the file the app ships.
@MainActor
@Suite("Shortcuts' metadata")
struct ShortcutsMetadataTests {
    /// 06's actions: the title Shortcuts shows, the intent, and who may run it.
    static let actions: [(title: String, intent: any AppIntent.Type, policy: IntentAuthenticationPolicy)] = [
        ("Check internet", CheckInternetIntent.self, .alwaysAllowed),
        ("Get devices", GetDevicesIntent.self, .requiresAuthentication),
        ("Is device connected", IsDeviceConnectedIntent.self, .requiresAuthentication),
        ("Block internet", BlockInternetIntent.self, .requiresAuthentication),
        ("Allow internet", AllowInternetIntent.self, .requiresAuthentication),
        ("Change schedule for now", ChangeScheduleIntent.self, .requiresAuthentication),
        ("Turn guest Wi-Fi on or off", SetGuestWiFiIntent.self, .requiresAuthentication),
        ("Get guest Wi-Fi", GetGuestWiFiIntent.self, .alwaysAllowed),
        ("Share Wi-Fi", ShareWiFiIntent.self, .requiresLocalDeviceAuthentication),
        ("Get Wi-Fi password", GetWiFiPasswordIntent.self, .requiresLocalDeviceAuthentication),
        ("Wake device", WakeDeviceIntent.self, .requiresAuthentication),
        ("Set router lights", SetRouterLightsIntent.self, .requiresAuthentication),
        ("Turn Wi-Fi on or off", SetWiFiIntent.self, .requiresAuthentication),
        ("Turn VPN device on or off", SetVPNClientIntent.self, .requiresAuthentication),
        ("Restart router", RestartRouterIntent.self, .requiresAuthentication),
        ("Open device", OpenDeviceIntent.self, .requiresAuthentication),
        ("Turn port forwarding on or off", SetPortForwardingIntent.self, .requiresAuthentication),
        ("Set DNS servers for devices", SetDNSServersIntent.self, .requiresAuthentication),
    ]

    @Test("Shortcuts lists 06's actions, by their titles, each with a description; no Siri phrases")
    func listed() throws {
        let metadata = try Self.metadata()
        let actions = try #require(metadata["actions"] as? [String: [String: Any]])
        #expect(Set(actions.keys) == Set(Self.actions.map { String(describing: $0.intent) }))
        for action in Self.actions {
            let listed = try #require(actions[String(describing: action.intent)], "\(action.title) isn't listed")
            #expect(Self.text(listed["title"]) == action.title)
            let description = (listed["descriptionMetadata"] as? [String: Any])?["descriptionText"]
            #expect(Self.text(description)?.isEmpty == false, "\(action.title) has no description")
            #expect(listed["isDiscoverable"] as? Bool == true, "\(action.title) is hidden")
        }
        for siri in ["autoShortcuts", "assistantIntents", "negativePhrases"] {
            #expect((metadata[siri] as? [Any])?.isEmpty == true, "\(siri) isn't empty")
        }
    }

    @Test("Face ID for the passwords, allowed while locked for the two that only read, otherwise an unlocked iPhone")
    func authentication() throws {
        let actions = try #require(try Self.metadata()["actions"] as? [String: [String: Any]])
        for action in Self.actions {
            #expect(action.intent.authenticationPolicy == action.policy, "\(action.title)")
            let listed = actions[String(describing: action.intent)]
            #expect(listed?["isAuthPolExplicit"] as? Bool == true, "\(action.title): Shortcuts doesn't see its policy")
        }
    }

    @Test("Every text Shortcuts shows is translated", arguments: ["de", "fr", "it"])
    func translated(language: String) throws {
        let texts = Self.texts(in: try Self.metadata())
        #expect(texts.count > 50 && texts.contains("Turn ${on} the guest Wi-Fi ${duration}"))
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))
        let missing = "\u{0}"
        let untranslated = texts.filter { bundle.localizedString(forKey: $0, value: missing, table: nil) == missing }
        #expect(untranslated.isEmpty, "\(untranslated.sorted())")
    }

    /// App Store Connect refuses a build whose actions name Apple's products, e.g. "this iPhone" in a description
    /// (ITMS-90626, 08). Its email named "iphone"; "siri" and "apple" are known too, and the others are as likely.
    @Test("No Apple product names in what Shortcuts shows, in any language, nor in the iPad's wording")
    func noProductNames() throws {
        let texts = Self.texts(in: try Self.metadata())
        let names = /(?i)\b(siri|apple|iphone|ipad|ipados|ipod|ios|macos)\b/
        for language in ["en", "de", "fr", "it"] {
            let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            // The iPad's and the Mac's wording is in the stringsdict, as a device's variation.
            let variations = NSDictionary(contentsOf: bundle.bundleURL.appending(path: "Localizable.stringsdict"))
            for text in texts {
                var shown = [bundle.localizedString(forKey: text, value: text, table: nil)]
                if let variation = variations?[text] { shown += Self.strings(in: variation) }
                for string in shown {
                    #expect(string.firstMatch(of: names) == nil, "\(language): \(string)")
                }
            }
        }
    }

    /// Every string in a property list's value.
    static func strings(in node: Any) -> [String] {
        switch node {
        case let string as String: [string]
        case let dictionary as [String: Any]: dictionary.values.flatMap(Self.strings)
        case let array as [Any]: array.flatMap(Self.strings)
        default: []
        }
    }

    /// The App Intents metadata in the app, as Shortcuts reads it.
    static func metadata() throws -> [String: Any] {
        let url = try #require(
            Bundle.main.url(forResource: "extract", withExtension: "actionsdata", subdirectory: "Metadata.appintents"))
        return try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    /// A text's key, e.g. a title's.
    static func text(_ node: Any?) -> String? {
        (node as? [String: Any])?["key"] as? String
    }

    /// Every text in the metadata: titles, descriptions, parameters, choices, and the sentences actions read as.
    static func texts(in node: Any) -> Set<String> {
        var texts = Set<String>()
        if let node = node as? [String: Any] {
            if node["alternatives"] != nil, let key = node["key"] as? String, !key.isEmpty { texts.insert(key) }
            if let sentence = node["formatString"] as? String, !sentence.isEmpty { texts.insert(sentence) }
            for value in node.values { texts.formUnion(Self.texts(in: value)) }
        } else if let node = node as? [Any] {
            for value in node { texts.formUnion(Self.texts(in: value)) }
        }
        return texts
    }
}
