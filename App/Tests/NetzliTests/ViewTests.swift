import InternetBoxKit
import LiveMetrics
import SwiftUI
import Testing
import UIKit

@testable import Netzli

/// 07 › P1.3: `.advanced()` hides what 05 marks Advanced while Advanced mode is off. Nothing Advanced exists before P2
/// and P4, so a sample view stands in.
@MainActor
@Suite("Advanced mode")
struct AdvancedTests {
    static let space = CGSize(width: 390, height: 844)

    @Test(".advanced() hides its content while Advanced mode is off")
    func hidden() {
        let off = UIHostingController(rootView: Text(verbatim: "Port forwarding").advanced())
        #expect(off.sizeThatFits(in: Self.space) == .zero)

        let on = UIHostingController(
            rootView: Text(verbatim: "Port forwarding").advanced().environment(\.advancedMode, true))
        let size = on.sizeThatFits(in: Self.space)
        #expect(size.width > 0 && size.height > 0)
    }
}

/// 01 › *Names and icons*: every device type has an SF Symbol, in one table.
@Suite("Device icons")
struct DeviceIconsTests {
    @Test("Every device type of the router has an entry")
    func everyType() {
        for type in InternetBox.Devices.deviceTypes {
            #expect(DeviceIcons.table[type.lowercased()] != nil, "\(type)")
        }
        #expect(Set(DeviceIcons.table.keys) == Set(InternetBox.Devices.deviceTypes.map { $0.lowercased() }))
    }

    /// iOS 18 is the oldest the app runs on: run the tests on an iOS 18 simulator too when changing the table.
    @Test("Every symbol exists on this iOS")
    func symbolsExist() {
        for (type, entry) in DeviceIcons.table {
            #expect(UIImage(systemName: entry.symbol) != nil, "\(type): \(entry.symbol)")
        }
        for (_, type) in DeviceIcons.keywords {
            #expect(DeviceIcons.table[type] != nil, "\(type)")
        }
    }

    @Test("The router's own types get the symbol of a word in them; unknown ones the generic symbol")
    func ownTypes() {
        #expect(DeviceIcons.symbol(for: "smartphone") == "iphone")
        #expect(DeviceIcons.symbol(for: "Tablette") == "ipad.landscape")
        #expect(DeviceIcons.symbol(for: "iPhone") == "iphone")
        #expect(DeviceIcons.symbol(for: "Android Phone") == "iphone")
        #expect(DeviceIcons.symbol(for: "iPad") == "ipad")
        #expect(DeviceIcons.symbol(for: "Apple TV") == "appletv")
        #expect(DeviceIcons.symbol(for: "Smart TV") == "tv")
        #expect(DeviceIcons.symbol(for: "MacBook Pro") == "laptopcomputer")
        #expect(DeviceIcons.symbol(for: "Synology NAS") == "externaldrive.connected.to.line.below")
        #expect(DeviceIcons.symbol(for: "Toaster") == DeviceIcons.generic.symbol)
        #expect(DeviceIcons.symbol(for: "") == DeviceIcons.generic.symbol)
        #expect(DeviceIcons.symbol(for: nil) == DeviceIcons.generic.symbol)
    }
}

/// Live's large figures (01 › Live, *Internet*): side by side when they fit, whatever the speeds.
@MainActor
@Suite("Speed figures")
struct SpeedFiguresTests {
    /// From the narrowest numbers to the widest ones, in each unit.
    static let speeds: [Speed?] = [
        nil, Speed(down: 0, up: 0), Speed(down: 5_000_000, up: 640_000), Speed(down: 88_800_000, up: 12_300_000),
        Speed(down: 999_000, up: 1_230_000_000),
    ]

    static func height(_ speed: Speed?, width: CGFloat, size: DynamicTypeSize = .large) -> CGFloat {
        let figures = UIHostingController(rootView: SpeedFigures(speed: speed).environment(\.dynamicTypeSize, size))
        return figures.sizeThatFits(in: CGSize(width: width, height: 1000)).height
    }

    @Test("Side by side, a size smaller, or stacked: the width and the text size decide, not the speeds")
    func sameForEverySpeed() {
        for size in [DynamicTypeSize.large, .xxxLarge] {
            for width in stride(from: 250, through: 450, by: 10) {
                let heights = Set(Self.speeds.map { Self.height($0, width: CGFloat(width), size: size) })
                #expect(heights.count == 1, "\(size), \(width) points: \(heights)")
            }
        }
    }

    @Test("Side by side on the narrowest iPhones, 375 points wide, whose list rows are 311 points wide")
    func narrowestIPhones() {
        let stacked = Self.height(nil, width: 100)
        for speed in Self.speeds {
            #expect(Self.height(speed, width: 311) < stacked)
        }
    }
}
