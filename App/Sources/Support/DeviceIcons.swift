import Foundation
import InternetBoxKit

/// Device icons (01 › *Names and icons*): an SF Symbol and a plain name for each of the router's device types
/// (`InternetBox.Devices.deviceTypes`, pyinternetbox's `DEVICE_TYPES`). The router also sends types of its own, e.g.
/// "iPhone" or "Android Phone": they get the symbol of a word in them, and unknown ones the generic symbol.
enum DeviceIcons {
    struct Entry {
        var symbol: String
        var name: LocalizedStringResource
    }

    static let generic = Entry(symbol: "questionmark.circle", name: "Unknown device")

    /// By the router's type, in lower case.
    static let table: [String: Entry] = [
        "generic": generic,
        "computer": Entry(symbol: "desktopcomputer", name: "Desktop computer"),
        "laptop": Entry(symbol: "laptopcomputer", name: "Laptop"),
        "tv": Entry(symbol: "tv", name: "TV"),
        "storage": Entry(symbol: "externaldrive.connected.to.line.below", name: "Network storage"),
        "dect": Entry(symbol: "phone", name: "Cordless phone"),
        "smartphone": Entry(symbol: "iphone", name: "Smartphone"),
        "tablette": Entry(symbol: "ipad.landscape", name: "Tablet"),
        "ipad": Entry(symbol: "ipad", name: "iPad"),
        "gameconsole": Entry(symbol: "gamecontroller", name: "Game console"),
        "printer": Entry(symbol: "printer", name: "Printer"),
        "avplayer": Entry(symbol: "play.rectangle", name: "AV player"),
        "chromecast": Entry(symbol: "tv.and.mediabox", name: "Media player"),
        "wlan box": Entry(symbol: "wifi.router", name: "WLAN-Box"),
        "starwifi5": Entry(symbol: "wifi.router", name: "WLAN-Box 5"),
        "starwifi5pro": Entry(symbol: "wifi.router", name: "WLAN-Box 5 Pro"),
        "imaging": Entry(symbol: "camera", name: "Digital camera"),
        "liveradio": Entry(symbol: "radio", name: "Internet radio"),
        "speaker": Entry(symbol: "hifispeaker", name: "Speaker"),
        "sonos-speaker": Entry(symbol: "hifispeaker.2", name: "Sonos speaker"),
        "generic-speaker": Entry(symbol: "speaker.wave.2", name: "Other speaker"),
        "wireless repeater": Entry(symbol: "wifi", name: "Wi-Fi repeater"),
        "miscellaneous": Entry(symbol: "ellipsis.circle", name: "Other"),
        "tv box": Entry(symbol: "tv.and.mediabox", name: "Swisscom TV-Box"),
        "tv box ip1800": Entry(symbol: "tv.and.mediabox", name: "Swisscom Box 21"),
        "tv box ip2000": Entry(symbol: "tv.and.mediabox", name: "Swisscom Box"),
        "tv box ip2300": Entry(symbol: "tv.and.mediabox", name: "Swisscom TV-Box 5"),
        "apple-tv": Entry(symbol: "appletv", name: "Apple TV"),
        "dect repeater": Entry(symbol: "phone.connection", name: "DECT repeater"),
        "ethernet switch": Entry(symbol: "rectangle.connected.to.line.below", name: "Network switch"),
        "circle-camera": Entry(symbol: "web.camera", name: "Security camera"),
        "camera": Entry(symbol: "camera", name: "Camera"),
        "video-camera": Entry(symbol: "video", name: "Video camera"),
        "homeplug": Entry(symbol: "powerplug", name: "Powerline adapter"),
        "swisscom smart switch": Entry(symbol: "switch.2", name: "Smart switch"),
        "ha-switch": Entry(symbol: "poweroutlet.type.j", name: "Smart plug"),
        "bulb": Entry(symbol: "lightbulb", name: "Light bulb"),
        "lamp-1": Entry(symbol: "lamp.desk", name: "Desk lamp"),
        "lamp-2": Entry(symbol: "lamp.floor", name: "Floor lamp"),
        "lamp-3": Entry(symbol: "lamp.table", name: "Table lamp"),
        "lamp-4": Entry(symbol: "lamp.ceiling", name: "Ceiling light"),
        "lamp-5": Entry(symbol: "chandelier", name: "Chandelier"),
        "led-strip": Entry(symbol: "light.strip.2", name: "LED strip"),
        "xmas-tree": Entry(symbol: "tree", name: "Christmas tree"),
        "ule": Entry(symbol: "dot.radiowaves.right", name: "Smart home device"),
        "small-button": Entry(symbol: "button.programmable", name: "Wi-Fi button"),
        "netatmo-outdoor": Entry(symbol: "thermometer.sun", name: "Weather station"),
        "netatmo-additional": Entry(symbol: "sensor", name: "Weather sensor"),
        "netatmo-indoor": Entry(symbol: "thermometer.medium", name: "Indoor sensor"),
        "coffee-maker": Entry(symbol: "cup.and.saucer", name: "Coffee machine"),
        "fan": Entry(symbol: "fan", name: "Fan"),
        "gigaset": Entry(symbol: "phone", name: "Gigaset phone"),
        "motion-sensor": Entry(symbol: "figure.walk.motion", name: "Motion sensor"),
        "heating": Entry(symbol: "heater.vertical", name: "Heating"),
        "smart-watch": Entry(symbol: "applewatch", name: "Smartwatch"),
        "remote-control": Entry(symbol: "av.remote", name: "Remote control"),
        "white-goods": Entry(symbol: "washer", name: "Household appliance"),
        "irobot": Entry(symbol: "circle.circle", name: "Robot vacuum"),
        "square": Entry(symbol: "square", name: "Square"),
        "circle": Entry(symbol: "circle", name: "Circle"),
        "triangle": Entry(symbol: "triangle", name: "Triangle"),
    ]

    /// Words in the router's own types, e.g. "iPhone" or "Android Phone", in the order they're looked for.
    static let keywords: [(word: String, type: String)] = [
        ("ipad", "ipad"), ("tablet", "tablette"), ("watch", "smart-watch"), ("phone", "smartphone"),
        ("laptop", "laptop"), ("notebook", "laptop"), ("macbook", "laptop"), ("computer", "computer"),
        ("desktop", "computer"), ("apple tv", "apple-tv"), ("tv", "tv"), ("printer", "printer"),
        ("speaker", "speaker"), ("console", "gameconsole"), ("camera", "camera"), ("switch", "ethernet switch"),
        ("storage", "storage"), ("nas", "storage"), ("repeater", "wireless repeater"),
    ]

    /// The entry for a device's type, e.g. "smartphone", "iPhone" or nil.
    static func entry(for type: String?) -> Entry {
        guard let type = type?.lowercased(), !type.isEmpty else { return generic }
        if let entry = table[type] { return entry }
        if let keyword = keywords.first(where: { type.contains($0.word) }), let entry = table[keyword.type] {
            return entry
        }
        return generic
    }

    static func symbol(for type: String?) -> String { entry(for: type).symbol }
}
