import Foundation
import Testing

@testable import InternetBoxKit

/// What an Internet Box 5 Pro answers differently (pyinternetbox 0.8.0, firmware 15.21.34; 03 › Quirks to keep), from
/// answers written after its own, shortened. The golden requests check the calls of its Wi-Fi changes.
@Suite("Internet Box 5 Pro")
struct InternetBox5ProTests {
    /// Its 6 GHz radio, `NeMo/Intf/rad6g0:get`.
    static let sixGHzRadio: JSONValue = [
        "OperatingFrequencyBand": "6GHz", "Channel": 53, "AutoChannelEnable": true, "AutoChannelSelecting": false,
        "PossibleChannels": "1,5,9,13,17,21,25,29,33,37,41,45,49,53,57,61,65,69,73,77,81,85,89,93",
        "CurrentOperatingChannelBandwidth": "320MHz-1", "OperatingChannelBandwidth": "Auto",
        "MaxChannelBandwidth": "320MHz", "ChannelLoad": 0, "Interference": 0, "Noise": -83, "RadioStatus": "Up",
        "ActiveAssociatedDevices": 0,
    ]

    @Test("Its 6 GHz radio: channels 1 to 93, every fourth, and widths up to 320 MHz")
    func sixGHzRadio() {
        let radio = RadioStatus(json: Self.sixGHzRadio)
        #expect(radio.band == .sixGHz)
        #expect(radio.channel == 53 && radio.isAutoChannel == true)
        #expect(radio.possibleChannels == Array(stride(from: 1, through: 93, by: 4)))
        #expect(radio.channelWidth == "320MHz-1" && radio.channelWidthSetting == "Auto")
        #expect(InternetBox.WiFi.channels(.sixGHz, possible: radio.possibleChannels ?? []) == radio.possibleChannels)
        #expect(InternetBox.WiFi.channels(.sixGHz, possible: []).isEmpty, "no channels without the radio's")
        #expect(InternetBox.WiFi.channelWidths(.sixGHz) == ["80MHz", "160MHz", "Auto"])
    }

    @Test("Radios by name, or by number for an Internet Box 4's; a scan waits up to 2 minutes")
    func radiosByName() async throws {
        let router = EndpointRouter()
        let wifi = InternetBox(connection: router).wifi
        _ = try await wifi.radio("rad6g0")
        _ = try await wifi.radio(id: 1)
        _ = try await wifi.scan("rad2g0")
        _ = try await wifi.scan(id: 0)
        let calls = await router.calls
        #expect(
            calls.map(\.endpoint) == [
                "NeMo/Intf/rad6g0:get", "NeMo/Intf/wifi1_bcm:get", "NeMo/Intf/rad2g0:scan", "NeMo/Intf/wifi0_bcm:scan",
            ])
        #expect(calls.map(\.timeout) == [.seconds(30), .seconds(30), .seconds(120), .seconds(120)])
        #expect(InternetBox.WiFi.scanTimeout == .seconds(120))
        for name in ["rad5g0:scan", "rad5g0/../x", "", "rad 5"] {
            #expect(await routerError { try await wifi.radio(name) }?.kind == "invalidInput", "\(name)")
            #expect(await routerError { try await wifi.scan(name) }?.kind == "invalidInput", "\(name)")
        }
        #expect(await router.calls.count == 4, "refused before sending")
    }

    @Test("The registry takes a radio's number or name, like pyinternetbox")
    func registryRadios() async throws {
        let router = EndpointRouter()
        let box = InternetBox(connection: router)
        for id: JSONValue in [0, "1", "rad6g0"] {
            _ = try await FunctionRegistry.call("wifi.radio", arguments: ["id": id], on: box)
        }
        _ = try await FunctionRegistry.call("wifi.scan", arguments: ["id": "rad5g0"], on: box)
        #expect(
            await router.endpoints == [
                "NeMo/Intf/wifi0_bcm:get", "NeMo/Intf/wifi1_bcm:get", "NeMo/Intf/rad6g0:get", "NeMo/Intf/rad5g0:scan",
            ])
        await #expect(throws: RouterError.self) {
            try await FunctionRegistry.call("wifi.radio", arguments: ["id": "rad6g0:scan"], on: box)
        }
    }

    @Test("A radio that's off reads -274 °C: no reading")
    func temperatureBelowAbsoluteZero() {
        let sensors = TemperatureSensor.list(
            in: [
                "cpu": ["Value": 68, "Enable": true, "Status": "Enabled"],
                "rad6g0": ["Value": -274, "Enable": true, "Status": "Enabled"],
            ])
        #expect(sensors.map(\.celsius) == [68, nil])
        #expect(sensors.hottest?.name == "cpu")
    }

    @Test("Thermal mitigation reads \"Monitoring\" while it isn't too hot: Normal, not Hot (08 › Q7)")
    func mitigationMonitoring() {
        let mitigation = ThermalMitigation(json: ["Status": "Monitoring"])
        #expect(!mitigation.isOn)
        let sensors = TemperatureSensor.list(in: ["cpu": ["Value": 70, "Enable": true, "Status": "Enabled"]])
        #expect(TemperatureLevel(sensors: sensors, mitigation: mitigation) == .normal)
    }
}
