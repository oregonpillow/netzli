import Foundation

/// The device list's search, filters and sorting (01 › Devices).
public enum DeviceList {
    /// The filters above the list.
    public enum Filter: String, Sendable, Hashable, CaseIterable {
        case all
        case wifi
        case wired
        case guest
        /// Blocked now by their schedule.
        case blocked
    }

    /// How the connected devices are sorted. Offline devices are always sorted by when they were last seen.
    public enum Sort: String, Sendable, Hashable, CaseIterable {
        case name
        /// The busiest first: by their speed now, download and upload together.
        case activity
        case lastSeen
    }

    /// The devices that pass the filter and match the search.
    ///
    /// - Parameter blocked: the MAC addresses of the devices their schedule blocks now.
    public static func filtered(
        _ devices: [DeviceSummary], filter: Filter, search: String, blocked: Set<String>
    ) -> [DeviceSummary] {
        devices.filter { device in
            guard device.matches(search: search) else { return false }
            switch filter {
            case .all: return true
            case .wifi: return device.isOnWiFi && !device.isOnGuestWiFi
            case .wired: return device.isWired
            case .guest: return device.isOnGuestWiFi
            case .blocked: return device.mac.map(blocked.contains) ?? false
            }
        }
    }

    /// Connected devices by `sort`, offline ones by when they were last seen, the most recent first.
    ///
    /// - Parameter activity: for `.activity`, the devices' speeds now in bit/s, by MAC address in upper case. Devices
    ///   without one come after those with one, by name.
    public static func sorted(
        _ devices: [DeviceSummary], by sort: Sort, activity: [String: Double] = [:]
    ) -> [DeviceSummary] {
        devices.sorted { a, b in
            if a.isConnected != b.isConnected { return a.isConnected }
            if sort == .activity && a.isConnected {
                let first = a.mac.flatMap { activity[$0.uppercased()] }
                let second = b.mac.flatMap { activity[$0.uppercased()] }
                if first != second { return (first ?? -1) > (second ?? -1) }
                return byName(a, b)
            }
            if sort == .name && a.isConnected {
                return byName(a, b)
            }
            let first = a.lastConnectionDate ?? .distantPast
            let second = b.lastConnectionDate ?? .distantPast
            return first != second ? first > second : byName(a, b)
        }
    }

    static func byName(_ a: DeviceSummary, _ b: DeviceSummary) -> Bool {
        let order = (a.name ?? "").localizedStandardCompare(b.name ?? "")
        return order == .orderedSame ? (a.mac ?? "") < (b.mac ?? "") : order == .orderedAscending
    }

    /// The MAC address of this phone in the list (02 › This iPhone): the device with this phone's IPv4 address on the
    /// Wi-Fi, or else the one remembered for this router, if it's in the list.
    public static func thisDevice(in devices: [DeviceSummary], address: IPv4Address?, remembered: String?) -> String? {
        if let address = address?.description,
            let mac = devices.first(where: { $0.isConnected && $0.ip == address })?.mac
        {
            return mac
        }
        guard let remembered, devices.contains(where: { $0.mac == remembered }) else { return nil }
        return remembered
    }

    /// The device alone on the guest Wi-Fi, if there is one: the only connected device there, by MAC address in upper
    /// case. The router keeps no speeds for guest devices, but the guest access points' traffic is then this device's
    /// (04 › Guest Wi-Fi).
    public static func aloneOnGuestWiFi(_ devices: [DeviceSummary]) -> String? {
        let guests = devices.filter { $0.isConnected && $0.isOnGuestWiFi }
        guard guests.count == 1 else { return nil }
        return guests.first?.mac?.uppercased()
    }
}

extension DeviceSummary {
    public var isOnWiFi: Bool {
        if case .wifi = connection { true } else { false }
    }

    public var isOnGuestWiFi: Bool {
        if case .wifi(_, let guest) = connection { guest } else { false }
    }

    public var isWired: Bool {
        if case .ethernet = connection { true } else { false }
    }

    /// Whether the name, IP address, MAC address or manufacturer contains `search`, ignoring case and accents. MAC
    /// addresses match with or without separators. An empty search matches everything.
    public func matches(search: String) -> Bool {
        let search = search.trimmingCharacters(in: .whitespaces)
        guard !search.isEmpty else { return true }
        let compact = { (text: String) in text.filter(\.isHexDigit).lowercased() }
        if let mac, compact(search).count >= 2, compact(search).count == search.filter({ !":-. ".contains($0) }).count,
            compact(mac).contains(compact(search))
        {
            return true
        }
        return [name, ip, mac, manufacturer].contains { field in
            field?.range(of: search, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}
