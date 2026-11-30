import Foundation
import Testing

@testable import InternetBoxKit

@Suite("Device list and sharing Wi-Fi")
struct DeviceListTests {
    static func device(
        _ name: String, mac: String, ip: String? = nil, interface: String = "", band: String? = nil,
        connected: Bool = true, manufacturer: String? = nil, lastConnection: String = "2026-11-20T10:00:00Z"
    ) -> DeviceSummary {
        var json: [String: JSONValue] = [
            "Name": .string(name), "Key": .string(mac), "Active": .bool(connected), "InterfaceName": .string(interface),
            "LastConnection": .string(lastConnection),
        ]
        json["IPAddress"] = ip.map(JSONValue.string)
        json["OperatingFrequencyBand"] = band.map(JSONValue.string)
        json["Manufacturer"] = manufacturer.map(JSONValue.string)
        return DeviceSummary(json: .object(json))
    }

    static let devices = [
        device("Zoë's iPhone", mac: "AA:BB:CC:00:00:01", ip: "192.168.1.20", interface: "wl0", band: "5GHz"),
        device("apple TV", mac: "AA:BB:CC:00:00:02", ip: "192.168.1.21", interface: "ETH3", manufacturer: "Apple"),
        device("Guest phone", mac: "AA:BB:CC:00:00:03", ip: "10.128.0.12", interface: "wlguest2", band: "2.4GHz"),
        device(
            "Old laptop", mac: "AA:BB:CC:00:00:04", interface: "wl1", connected: false,
            lastConnection: "2026-11-01T10:00:00Z"),
        device(
            "Printer", mac: "AA:BB:CC:00:00:05", interface: "ETH4", connected: false,
            lastConnection: "2026-11-10T10:00:00Z"),
    ]

    @Test("Filters: Wi-Fi, wired, guest and blocked")
    func filters() {
        func names(_ filter: DeviceList.Filter, _ search: String = "") -> [String] {
            DeviceList.filtered(Self.devices, filter: filter, search: search, blocked: ["AA:BB:CC:00:00:02"])
                .compactMap(\.name)
        }
        #expect(names(.all).count == 5)
        #expect(names(.wifi) == ["Zoë's iPhone", "Old laptop"])
        #expect(names(.wired) == ["apple TV", "Printer"])
        #expect(names(.guest) == ["Guest phone"])
        #expect(names(.blocked) == ["apple TV"])
    }

    @Test("Search: name, IP address, MAC address with or without separators, manufacturer")
    func search() {
        func names(_ search: String) -> [String] {
            DeviceList.filtered(Self.devices, filter: .all, search: search, blocked: []).compactMap(\.name)
        }
        #expect(names("zoe") == ["Zoë's iPhone"], "ignoring case and accents")
        #expect(names("192.168.1.21") == ["apple TV"])
        #expect(names("10.128") == ["Guest phone"])
        #expect(names("aa:bb:cc:00:00:05") == ["Printer"])
        #expect(names("aabbcc000005") == ["Printer"])
        #expect(names("apple") == ["apple TV"])
        #expect(names("  ").count == 5)
        #expect(names("nothing like it").isEmpty)
    }

    @Test("Sorting: connected devices by name, activity or last seen, offline ones by last seen")
    func sorting() {
        let byName = DeviceList.sorted(Self.devices, by: .name).compactMap(\.name)
        #expect(byName == ["apple TV", "Guest phone", "Zoë's iPhone", "Printer", "Old laptop"])
        let bySeen = DeviceList.sorted(Self.devices, by: .lastSeen).compactMap(\.name)
        #expect(bySeen.suffix(2) == ["Printer", "Old laptop"])
        let speeds = ["AA:BB:CC:00:00:01": 2_000.0, "AA:BB:CC:00:00:02": 15_000_000, "AA:BB:CC:00:00:05": 9e9]
        let byActivity = DeviceList.sorted(Self.devices, by: .activity, activity: speeds).compactMap(\.name)
        #expect(byActivity == ["apple TV", "Zoë's iPhone", "Guest phone", "Printer", "Old laptop"])
    }

    @Test("This iPhone: by its address, otherwise the remembered device")
    func thisDevice() {
        let address = IPv4Address("192.168.1.20")
        #expect(DeviceList.thisDevice(in: Self.devices, address: address, remembered: nil) == "AA:BB:CC:00:00:01")
        #expect(
            DeviceList.thisDevice(in: Self.devices, address: address, remembered: "AA:BB:CC:00:00:04")
                == "AA:BB:CC:00:00:01", "the address wins: the private address may have changed")
        #expect(
            DeviceList.thisDevice(
                in: Self.devices, address: IPv4Address("172.20.10.2"), remembered: "AA:BB:CC:00:00:04")
                == "AA:BB:CC:00:00:04")
        #expect(DeviceList.thisDevice(in: Self.devices, address: nil, remembered: "AA:BB:CC:00:00:99") == nil)
    }

    @Test("Alone on the guest Wi-Fi: the only connected device there")
    func aloneOnGuestWiFi() {
        #expect(DeviceList.aloneOnGuestWiFi(Self.devices) == "AA:BB:CC:00:00:03")
        let visitor = Self.device("Visitor", mac: "aa:bb:cc:00:00:06", interface: "wlguest2")
        #expect(DeviceList.aloneOnGuestWiFi(Self.devices + [visitor]) == nil)
        // A device that left the guest Wi-Fi doesn't count.
        var left = visitor
        left.isConnected = false
        #expect(DeviceList.aloneOnGuestWiFi(Self.devices + [left]) == "AA:BB:CC:00:00:03")
        #expect(DeviceList.aloneOnGuestWiFi([visitor]) == "AA:BB:CC:00:00:06", "in upper case, like the router's lists")
        #expect(DeviceList.aloneOnGuestWiFi(Self.devices.filter { !$0.isOnGuestWiFi }) == nil)
    }

    @Test("Share Wi-Fi: the QR code's text, escaped")
    func qrCode() {
        #expect(
            WiFiQRCode.text(ssid: "Müller", password: "Sonnenblume-42", encryption: "WPA2-WPA3-Personal")
                == "WIFI:T:WPA;S:Müller;P:Sonnenblume-42;;")
        #expect(
            WiFiQRCode.text(ssid: #"a;b,c:d"e\f"#, password: "p;w", encryption: "WPA2-Personal", hidden: true)
                == #"WIFI:T:WPA;S:a\;b\,c\:d\"e\\f;P:p\;w;H:true;;"#)
        #expect(WiFiQRCode.text(ssid: "Café", password: nil, encryption: "None") == "WIFI:T:nopass;S:Café;;")
        #expect(WiFiQRCode.text(ssid: "Old", password: "12345", encryption: "WEP-128") == "WIFI:T:WEP;S:Old;P:12345;;")
    }
}
