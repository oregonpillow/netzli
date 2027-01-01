import Foundation
import InternetBoxKit

/// A saved router (02 › The app, *Router profiles*), keyed by its serial number. Its password is in the Keychain.
struct RouterProfile: Codable, Hashable, Identifiable, Sendable {
    /// The suggested router name, which can read differently from the Home tab in other languages.
    static var defaultName: String {
        String(
            localized: "router.defaultName", defaultValue: "Home",
            comment: "Suggested name for the user's router, not the Home tab")
    }

    var serialNumber: String
    /// The user's name for it, e.g. "Home".
    var name: String
    var address: RouterAddress
    /// Its IPv4 address on the home network, from `nmc.lan_ip`: the app talks to it there when it answers (02 ›
    /// Discovery, *Home address*).
    var homeAddress: RouterAddress?
    var username: String
    /// e.g. "IB4-00".
    var model: String?
    var firmware: String?
    /// The certificate the user chose to trust, when the router's can't be checked (02 › TLS).
    var pin: CertificatePin?
    var lastSeen: Date?
    /// Set after a refused login: the app asks for the password again before it logs in (06 › RouterAccess).
    var passwordNeeded = false
    /// This iPhone's MAC address on this router (02 › This iPhone).
    var thisDeviceMAC: String?
    /// The devices seen, by MAC address, with when the app first saw each (`NewDevices`).
    var seenDevices: [String: Date] = [:]
    /// When the device list was last shown, for the "New" badges.
    var deviceListShown: Date?
    /// The boot counter last seen, for the restart alert (06).
    var bootCounter: Int64?
    /// The addresses of the IP address conflicts last seen, for their alert (06).
    var conflicts: [String]?
    /// The public IPv4 address last seen, for its alert (06).
    var publicIPv4: String?

    var id: String { serialNumber }

    init(serialNumber: String, name: String, address: RouterAddress, username: String = "admin") {
        self.serialNumber = serialNumber
        self.name = name
        self.address = address
        self.username = username
    }
}

/// The file the profiles are kept in. A file with another version is thrown away (`Storage`).
struct ProfilesFile: Codable, Sendable {
    static let currentVersion = 1

    var version = ProfilesFile.currentVersion
    /// The router the app shows.
    var activeSerial: String?
    var profiles: [RouterProfile] = []
}

/// Which devices are new since the device list was last shown (01 › Devices): the profile keeps each MAC address with
/// when the app first saw it.
enum NewDevices {
    /// Notes the devices the app hasn't seen before. The first list of a router counts as seen long ago, so it isn't
    /// all new.
    static func record(_ macs: [String], in profile: inout RouterProfile, now: Date = .now) {
        let firstList = profile.seenDevices.isEmpty && profile.deviceListShown == nil
        for mac in macs where profile.seenDevices[mac] == nil {
            profile.seenDevices[mac] = firstList ? .distantPast : now
        }
        if firstList { profile.deviceListShown = now }
    }

    /// The devices first seen since `since`, usually when the list was last shown.
    static func new(in profile: RouterProfile, since: Date?) -> Set<String> {
        let since = since ?? .distantPast
        return Set(profile.seenDevices.filter { $0.value > since }.keys)
    }
}
