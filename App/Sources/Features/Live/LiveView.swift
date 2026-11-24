import SwiftUI

/// Live (01 › Live): what the network is doing right now. It comes with P2.
struct LiveView: View {
    var body: some View {
        ContentUnavailableView(
            "Live", systemImage: "waveform.path.ecg",
            description: Text("What your network is doing right now, as it happens. Coming in a later version.")
        )
        .navigationTitle("Live")
    }
}

#Preview {
    NavigationStack {
        LiveView()
    }
}
