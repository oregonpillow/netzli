// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "InternetBoxKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "InternetBoxKit", targets: ["InternetBoxKit"]),
        .library(name: "LiveMetrics", targets: ["LiveMetrics"]),
        .library(name: "DemoRouter", targets: ["DemoRouter"]),
        .executable(name: "ibox-probe", targets: ["ibox-probe"]),
    ],
    targets: [
        // Its messages for people are in Resources/Localizable.xcstrings (01 › *Accessibility and languages*).
        .target(name: "InternetBoxKit", dependencies: ["CResolv"], resources: [.process("Resources")]),
        // The system's resolver library (libresolv), for the DNS servers the phone uses (02 › Discovery).
        .systemLibrary(name: "CResolv", path: "Sources/CResolv"),
        .target(name: "LiveMetrics", dependencies: ["InternetBoxKit"]),
        .target(
            name: "DemoRouter",
            dependencies: ["InternetBoxKit"],
            // The demo's device names in other languages are in Resources/Localizable.xcstrings.
            resources: [.copy("Resources/Fixtures"), .process("Resources/Localizable.xcstrings")]
        ),
        .executableTarget(name: "ibox-probe", dependencies: ["InternetBoxKit", "LiveMetrics"]),
        .testTarget(name: "InternetBoxKitTests", dependencies: ["InternetBoxKit", "DemoRouter"]),
        .testTarget(name: "LiveMetricsTests", dependencies: ["LiveMetrics", "InternetBoxKit", "DemoRouter"]),
        .testTarget(name: "E2ETests", dependencies: ["InternetBoxKit", "DemoRouter"]),
    ],
    swiftLanguageModes: [.v6]
)
