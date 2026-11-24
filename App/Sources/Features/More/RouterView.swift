import InternetBoxKit
import SwiftUI

/// More › Router (01): model, firmware, uptime, starts and why it last started, the lights and the temperatures.
/// *Restart* comes with P3, backups (A) with P4.
struct RouterView: View {
    @Environment(RouterStore.self) private var router
    @Environment(MoreStore.self) private var more

    var body: some View {
        List {
            Section {
                LoadedRows(router.info, retry: { await more.loadRouter() }) {
                    LabeledContent("Model", value: Words.model(router.info.value?.modelName))
                    LabeledContent("Firmware", value: router.info.value?.softwareVersion ?? "15.21.36")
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
                    LabeledContent("Last start") {
                        VStack(alignment: .trailing) {
                            if let date = last.bootDate {
                                Text(Words.dayAndTime(date))
                            }
                            if let cause = Words.cause(last.cause(in: history)) {
                                Text(cause)
                            }
                        }
                    }
                    .loadState(router.bootHistory)
                }
            }
            HealthSection()
            if LightRow.shows(more.statusLight) || LightRow.shows(more.wifiLight) {
                Section("Lights") {
                    LightRow(title: "Status light", light: more.statusLight)
                    LightRow(title: "Wi-Fi light", light: more.wifiLight)
                }
            }
        }
        .navigationTitle("Router")
        .refreshable { await more.loadRouter() }
        .task { await more.loadRouter() }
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

private struct LightRow: View {
    var title: LocalizedStringKey
    var light: Loaded<LightStatus>

    /// Whether there's something to show, or its shape while it loads.
    static func shows(_ light: Loaded<LightStatus>) -> Bool {
        light.value != nil || light.isPlaceholder
    }

    var body: some View {
        if Self.shows(light) {
            LabeledContent(title) {
                if let brightness = light.value?.brightness {
                    Text(brightness > 0 ? Words.percent(Double(brightness) / 100) : Words.onOff(false))
                } else {
                    Text(verbatim: "100 %")
                }
            }
            .loadState(light)
        }
    }
}

#Preview {
    DemoPreview {
        NavigationStack {
            RouterView()
        }
    }
}
