import DemoRouter
import Foundation
import InternetBoxKit

@testable import Netzli

/// Storage of a test's own: a folder, settings and Keychain items that nothing else uses. `remove()` deletes them.
@MainActor
struct TestStorage {
    let name = "netzli.tests.\(UUID().uuidString)"
    let storage: Storage

    init() {
        storage = Storage(
            directory: URL.temporaryDirectory.appending(path: name, directoryHint: .isDirectory),
            defaults: UserDefaults(suiteName: name)!, keychain: Keychain(service: name))
    }

    func remove() {
        storage.reset()
        storage.defaults.removePersistentDomain(forName: name)
    }
}

enum TestDates {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }()

    /// A Tuesday, at `hour` in Zurich.
    static func tuesday(at hour: Int, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 3, day: 9, hour: hour, minute: minute))!
    }
}

extension DeviceSummary {
    /// A device as `devices.summary()` gives it.
    static func sample(
        _ mac: String, name: String, connected: Bool = true, ip: String? = nil, type: String? = nil
    ) -> DeviceSummary {
        var json: [String: JSONValue] = [
            "Key": .string(mac), "Name": .string(name), "Active": .bool(connected), "InterfaceName": "ETH1",
        ]
        if let ip { json["IPAddress"] = .string(ip) }
        if let type { json["DeviceType"] = .string(type) }
        return DeviceSummary(json: .object(json))
    }
}

extension RouterStore {
    /// The demo household's router, without the app around it.
    static func demo(now: Date = .now, calendar: Calendar = .current) throws -> (RouterStore, DemoRouter) {
        let demo = try DemoRouter.household(now: now, calendar: calendar)
        return (RouterStore(profile: AppModel.demoProfile(now: now), link: .demo(demo)), demo)
    }
}
