#if DEBUG
    import SwiftUI

    /// Previews show the demo (02 › Demo), with storage of their own.
    struct DemoPreview<Content: View>: View {
        @State private var app: AppModel
        private let content: Content

        init(advanced: Bool = false, @ViewBuilder content: () -> Content) {
            _app = State(initialValue: AppModel.preview(advanced: advanced))
            self.content = content()
        }

        var body: some View {
            if let router = app.router {
                content
                    .changeHost()
                    .environment(app)
                    .environment(router)
                    .environment(router.devices)
                    .environment(router.wifi)
                    .environment(router.more)
                    .environment(router.speedTest)
                    .environment(router.live)
                    .environment(router.changes)
                    .environment(\.advancedMode, app.advancedMode)
                    .task { await router.refresh() }
            } else {
                ProgressView()
            }
        }
    }

    extension AppModel {
        /// The demo, for previews: nothing is kept where the app keeps its data.
        static func preview(advanced: Bool = false) -> AppModel {
            let suite = "netzli.preview"
            let defaults = UserDefaults(suiteName: suite) ?? .standard
            defaults.removePersistentDomain(forName: suite)
            let storage = Storage(
                directory: URL.temporaryDirectory.appending(path: "NetzliPreview", directoryHint: .isDirectory),
                defaults: defaults, keychain: Keychain(service: suite))
            return AppModel(
                storage: storage,
                launch: LaunchOptions(arguments: ["Netzli", "-demo"] + (advanced ? ["-advanced"] : [])))
        }
    }
#endif
