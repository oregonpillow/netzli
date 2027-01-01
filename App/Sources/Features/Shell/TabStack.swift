import SwiftUI

/// A tab's screens (01 › Navigation): a stack, as on the iPhone. On a wide screen, e.g. the iPad's, Live, Devices and
/// More show their list with what's chosen in it alongside (07 › P8.1). Both keep the tab's path, so a window that
/// gets narrower or wider, e.g. in Split View, keeps what it shows.
struct TabStack<Root: View, Empty: View>: View {
    @Binding var path: [Route]
    /// Whether the list and what's chosen in it show side by side when there's room.
    let splits: Bool
    @ViewBuilder let root: () -> Root
    /// What shows alongside the list until something's chosen.
    @ViewBuilder let empty: () -> Empty
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Both, unless the list's button hides it.
    @State private var columns = NavigationSplitViewVisibility.all

    var body: some View {
        if splits, sizeClass == .regular {
            NavigationSplitView(columnVisibility: $columns) {
                root()
                    .withBanner()
                    .environment(\.listSelection, selection)
                    .navigationSplitViewColumnWidth(min: 320, ideal: 400, max: 480)
            } detail: {
                NavigationStack(path: opened) {
                    if let chosen = path.first {
                        // The banner shows over the list, unless it's hidden.
                        RouteView(route: chosen)
                            .id(chosen)
                            .withRoutes(banner: columns == .detailOnly)
                    } else {
                        empty()
                    }
                }
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            NavigationStack(path: $path) {
                root()
                    .withRoutes()
            }
        }
    }

    /// The path's first screen is what's chosen in the list. Both set the path only when it changes: the list sets its
    /// selection again as it updates, and each time would update the list again.
    private var selection: Binding<Route?> {
        Binding(
            get: { path.first },
            set: { chosen in
                if chosen != path.first { path = chosen.map { [$0] } ?? [] }
            })
    }

    /// The screens opened from what's chosen.
    private var opened: Binding<[Route]> {
        Binding(
            get: { Array(path.dropFirst()) },
            set: { opened in
                if opened != Array(path.dropFirst()) { path = Array(path.prefix(1)) + opened }
            })
    }
}

extension TabStack where Empty == EmptyView {
    /// A tab that's a stack on every screen.
    init(path: Binding<[Route]>, @ViewBuilder root: @escaping () -> Root) {
        self.init(path: path, splits: false, root: root, empty: { EmptyView() })
    }
}

extension TabStack {
    /// A tab whose list and what's chosen in it show side by side when there's room.
    init(
        path: Binding<[Route]>, @ViewBuilder root: @escaping () -> Root,
        @ViewBuilder whenNothingChosen empty: @escaping () -> Empty
    ) {
        self.init(path: path, splits: true, root: root, empty: empty)
    }
}

extension EnvironmentValues {
    /// What's chosen in a tab's list while it shows alongside (`TabStack`): the list's selection. Nil in a stack, where
    /// a row opens its screen instead.
    @Entry var listSelection: Binding<Route?>?
}
