import InternetBoxKit
import SwiftUI

/// More › Router (01): model, firmware, serial number and MAC address, uptime, starts and why it last started,
/// *Restart*, the lights and the temperatures, and in Advanced mode, backups.
struct RouterView: View {
    @Environment(RouterStore.self) private var router
    @Environment(MoreStore.self) private var more
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At the accessibility text sizes, values go under their labels, at the start of the row.
        let isStacked = dynamicTypeSize.isAccessibilitySize
        List {
            Section {
                LoadedRows(router.info, retry: { await more.loadRouter() }) {
                    LabeledContent("Model", value: Words.model(router.info.value?.modelName))
                    LabeledContent("Firmware", value: router.info.value?.softwareVersion ?? "15.21.36")
                    if let serial = router.info.value?.serialNumber, !serial.isEmpty {
                        CopyableRow(title: "Serial number", value: serial)
                    }
                    if let mac = router.info.value?.baseMAC, !mac.isEmpty {
                        CopyableRow(title: "MAC address", value: mac)
                    }
                    // A TimelineView is a row even when it shows nothing.
                    if router.uptime() != nil {
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            LabeledContent("Running for", value: Words.duration(router.uptime(at: context.date) ?? 0))
                        }
                    }
                }
                if let starts = more.rebootInfo.value?.bootCounter {
                    LabeledContent("Starts", value: starts.formatted())
                        .loadState(more.rebootInfo)
                }
                if let history = router.bootHistory.value, let last = history.last {
                    // The reason goes under the time, both at the end of the row: one beside the label, as a long
                    // reason, e.g. "Restarted from pyinternetbox-test", would push both under the label.
                    VStack(alignment: isStacked ? .leading : .trailing, spacing: 2) {
                        LabeledContent("Last start") {
                            if let date = last.bootDate {
                                Text(Words.dayAndTime(date))
                            }
                        }
                        if let cause = Words.cause(last.cause(in: history)) {
                            Text(cause)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(isStacked ? .leading : .trailing)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .loadState(router.bootHistory)
                }
            } footer: {
                if router.profile.address.isPlainHTTP {
                    Text(Words.unencrypted)
                }
            }
            Section {
                RestartButton()
            }
            BackupSection()
                .advanced()
            HealthSection()
            if LightRow.shows(more.statusLight) || LightRow.shows(more.wifiLight) {
                Section("Lights") {
                    LightRow(title: "Status light", light: .status, loaded: more.statusLight)
                    LightRow(title: "Wi-Fi light", light: .wireless, loaded: more.wifiLight)
                }
            }
        }
        .navigationTitle("Router")
        .refreshable { await more.loadRouter() }
        .task { await more.loadRouter() }
    }
}

/// *Restart router*, on Router and in Home's quick actions (01): it asks first, then the "Restarting…" screen waits
/// until the router answers again, and everything is read again.
struct RestartButton: View {
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline

    var body: some View {
        let phase = changes.phase(of: Self.change.key)
        Button {
            Task { await changes.perform(Self.change) }
        } label: {
            Label {
                VStack(alignment: .leading) {
                    ChangeLabel("Restart router", phase: phase)
                }
            } icon: {
                Image(systemName: "arrow.clockwise")
            }
        }
        .disabled(phase != nil || isOffline)
        .accessibilityIdentifier("restart")
    }

    /// `nmc.reboot`: it cuts every device off for a few minutes, this iPhone too (01 › Safety).
    static var change: Change<RouterAnswer> {
        Change("nmc.reboot", cutsOff: .restart) { try await $0.nmc.reboot() }
    }
}

/// Temperatures and memory, with "Normal" or "Hot" (08 › Q7).
private struct HealthSection: View {
    @Environment(RouterStore.self) private var router
    @Environment(MoreStore.self) private var more

    var body: some View {
        if !router.sensors.isHidden {
            Section {
                LoadedRows(router.sensors, retry: { await more.loadRouter() }) {
                    let sensors = (router.sensors.value ?? []).filter { $0.isEnabled && $0.celsius != nil }
                    if !sensors.isEmpty {
                        let level = TemperatureLevel(sensors: sensors, mitigation: router.mitigation.value)
                        LabeledContent("Temperature") {
                            Text(Words.temperatureLevel(level))
                                .foregroundStyle(level == .hot ? Color.orange : Color.secondary)
                        }
                        if router.mitigation.value?.isOn == true {
                            Text("The router slows itself down to cool off.")
                                .foregroundStyle(.orange)
                        }
                    }
                    ForEach(sensors, id: \.name) { sensor in
                        LabeledContent(
                            Words.sensor(sensor.name, capabilities: router.capabilities),
                            value: sensor.celsius.map(Words.celsius) ?? "")
                    }
                    if router.sensors.value == nil {
                        LabeledContent("Temperature", value: "Normal")
                        LabeledContent("Processor", value: "50 °C")
                    }
                }
                if let used = router.memory.value?.usedFraction {
                    LabeledContent("Memory used", value: Words.percent(used))
                        .loadState(router.memory)
                }
            } header: {
                Text("Health")
            }
        }
    }
}

/// A light's brightness, with a slider: off, then 30 to 100 % in steps of 10 %, as below 30 the lights are off (08 ›
/// H24). The change goes to the router when the slider is let go, or at once when VoiceOver moves it.
struct LightRow: View {
    /// The dimmest the lights get.
    static let dimmest = 30
    /// The slider's lowest position, a step below `dimmest`: off.
    static let offPosition = Double(dimmest - 10)

    var title: LocalizedStringKey
    var light: InternetBox.LED.Light
    var loaded: Loaded<LightStatus>
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.isOffline) private var isOffline
    /// Where the slider was moved to, until the router's answer is read back.
    @State private var asked: Double?
    @State private var isEditing = false

    /// Whether there's something to show, or its shape while it loads.
    static func shows(_ light: Loaded<LightStatus>) -> Bool {
        light.value != nil || light.isPlaceholder
    }

    var body: some View {
        if Self.shows(loaded) {
            let phase = changes.phase(of: Self.key(light))
            VStack(alignment: .leading) {
                LabeledContent {
                    Text(Self.words(Self.brightness(at: position)))
                        .monospacedDigit()
                } label: {
                    ChangeLabel(title, phase: phase)
                }
                Slider(value: binding, in: Self.offPosition...100, step: 10) {
                    Text(title)
                } minimumValueLabel: {
                    Image(systemName: "sun.min")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                } maximumValueLabel: {
                    Image(systemName: "sun.max")
                        .imageScale(.large)
                        .accessibilityHidden(true)
                } onEditingChanged: { editing in
                    isEditing = editing
                    if !editing, let asked { set(asked) }
                }
                .disabled(phase != nil || isOffline || loaded.value?.brightness == nil)
                .accessibilityValue(Self.words(Self.brightness(at: position)))
                .accessibilityIdentifier("\(light.rawValue)Light")
            }
            .loadState(loaded)
        }
    }

    private var position: Double {
        asked ?? Self.position(loaded.value?.brightness ?? 100)
    }

    private var binding: Binding<Double> {
        Binding {
            position
        } set: { value in
            asked = value
            // VoiceOver moves it without editing.
            if !isEditing { set(value) }
        }
    }

    private func set(_ value: Double) {
        let brightness = Self.brightness(at: value)
        // The same, e.g. off when the router's 10 % is off too.
        guard brightness != loaded.value?.brightness.map({ Self.brightness(at: Self.position($0)) }) else {
            asked = nil
            return
        }
        Task {
            await changes.perform(Self.change(light, brightness: brightness))
            asked = nil
        }
    }

    /// Where the slider shows the router's brightness: below `dimmest`, at off.
    static func position(_ brightness: Int) -> Double {
        brightness < dimmest ? offPosition : Double(brightness)
    }

    /// The brightness for the slider's position: 0 at off.
    static func brightness(at position: Double) -> Int {
        let brightness = Int(position.rounded())
        return brightness < dimmest ? 0 : brightness
    }

    /// "Off", or the brightness in percent.
    static func words(_ brightness: Int) -> String {
        brightness >= dimmest ? Words.percent(Double(brightness) / 100) : Words.onOff(false)
    }

    static func key(_ light: InternetBox.LED.Light) -> String {
        "led:\(light.rawValue)"
    }

    /// `led.set`: 0 (off) to 100.
    static func change(_ light: InternetBox.LED.Light, brightness: Int) -> Change<RouterAnswer> {
        Change(
            "led.set", arguments: ["type": .string(light.rawValue), "brightness": JSONValue(brightness)],
            key: key(light)
        ) { try await $0.led.set(light, brightness: brightness) }
    }
}

#Preview {
    DemoPreview {
        NavigationStack {
            RouterView()
        }
    }
}

#Preview("Advanced") {
    DemoPreview(advanced: true) {
        NavigationStack {
            RouterView()
        }
    }
}
