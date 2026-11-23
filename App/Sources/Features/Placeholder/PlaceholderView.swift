import SwiftUI

/// The app's only screen until P1 builds the real ones.
struct PlaceholderView: View {
    var isDemo = false

    var body: some View {
        ContentUnavailableView {
            Label("Netzli", systemImage: "network")
        } description: {
            Text("See what's on your home network and look after your Internet-Box. Coming soon.")
        }
        .safeAreaInset(edge: .top) {
            if isDemo {
                Text("Demo")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

#Preview {
    PlaceholderView()
}

#Preview("Demo") {
    PlaceholderView(isDemo: true)
}
