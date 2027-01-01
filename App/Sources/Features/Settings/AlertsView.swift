import SwiftUI
import UIKit

/// Settings › Alerts (06 › Alerts): a switch for each alert, off until turned on. Turning one on asks for permission to
/// send notifications the first time.
struct AlertsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    /// Notifications are off for Netzli in the Settings app.
    @State private var denied = false

    var body: some View {
        Form {
            Section {
                ForEach(AlertKind.allCases, id: \.self) { kind in
                    Toggle(isOn: binding(kind)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.title)
                            Text(kind.detail)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("alert-\(kind.rawValue)")
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(
                        "Alerts come when iOS lets the app check, which can be hours later, and only while this iPhone is at home or on the VPN."
                    )
                    if app.isDemo {
                        Text("The demo sends no alerts: they come from your own router.")
                    }
                }
            }
            if denied {
                Section {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                    }
                } footer: {
                    Text("Notifications are off for Netzli. Turn them on in the Settings app to get alerts.")
                }
            }
        }
        .navigationTitle("Alerts")
        .task { denied = await AlertNotifications.areDenied() }
    }

    /// On asks for permission first; an alert stays off while notifications are off for Netzli.
    private func binding(_ kind: AlertKind) -> Binding<Bool> {
        Binding(
            get: { app.alerts.contains(kind) },
            set: { on in
                guard on else {
                    app.alerts.remove(kind)
                    return
                }
                Task {
                    if await app.notifications.allow() {
                        app.alerts.insert(kind)
                        denied = false
                    } else {
                        denied = true
                    }
                }
            })
    }
}

extension AlertKind {
    /// Its switch, and the notification's title.
    var title: String {
        switch self {
        case .newDevice: String(localized: "New device")
        case .restarted: String(localized: "Router restarted")
        case .ipConflict: String(localized: "IP address conflict")
        case .publicAddress: String(localized: "Public IP address changed")
        }
    }

    var detail: String {
        switch self {
        case .newDevice: String(localized: "When a device connects for the first time.")
        case .restarted: String(localized: "With why, e.g. a firmware update or a power cut.")
        case .ipConflict: String(localized: "When two devices use the same IP address.")
        case .publicAddress:
            String(localized: "VPN devices set up with your router's address then need a new configuration.")
        }
    }
}

#Preview {
    DemoPreview {
        NavigationStack {
            AlertsView()
                .withRoutes()
        }
    }
}
