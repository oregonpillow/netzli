import InternetBoxKit
import SwiftUI

/// The icon picker (01 › Devices, *Header*): the router's device types (`devices.set_type`), each with its icon and
/// name. Choosing one closes it; the header shows the change's progress.
struct DeviceTypePicker: View {
    let mac: String
    /// The device's type now, e.g. "laptop", or one of the router's own, e.g. "iPhone".
    var current: String?
    @Environment(ChangeCoordinator.self) private var changes
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(InternetBox.Devices.deviceTypes, id: \.self) { type in
                let entry = DeviceIcons.entry(for: type)
                Button {
                    choose(type)
                } label: {
                    HStack {
                        Label {
                            Text(entry.name)
                        } icon: {
                            Image(systemName: entry.symbol)
                                .foregroundStyle(.tint)
                        }
                        Spacer()
                        if type == current?.lowercased() {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                                .accessibilityHidden(true)
                        }
                    }
                    .contentShape(.rect)
                }
                .foregroundStyle(.primary)
                .accessibilityAddTraits(type == current?.lowercased() ? .isSelected : [])
            }
            .navigationTitle("Icon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func choose(_ type: String) {
        dismiss()
        guard type != current?.lowercased() else { return }
        let mac = mac
        let changes = changes
        Task {
            await changes.perform(
                Change(
                    "devices.set_type", arguments: ["key": .string(mac), "device_type": .string(type)],
                    key: "type:\(mac)"
                ) { try await $0.devices.setType(key: mac, deviceType: type) })
        }
    }
}

#Preview {
    DemoPreview {
        DeviceTypePicker(mac: "02:00:00:00:00:0E", current: "computer")
    }
}
