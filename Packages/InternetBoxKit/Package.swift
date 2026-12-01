// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "InternetBoxKit",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "InternetBoxKit", targets: ["InternetBoxKit"]),
        .library(name: "LiveMetrics", targets: ["LiveMetrics"]),
        .library(name: "DemoRouter", targets: ["DemoRouter"]),
        .executable(name: "ibox-probe", targets: ["ibox-probe"]),
    ],
    targets: [
        .target(name: "InternetBoxKit", dependencies: ["CResolv"]),
        // The system's resolver library (libresolv), for the DNS servers the phone uses (02 › Discovery).
        .systemLibrary(name: "CResolv", path: "Sources/CResolv"),
        .target(name: "LiveMetrics", dependencies: ["InternetBoxKit"]),
        .target(
            name: "DemoRouter",
            dependencies: ["InternetBoxKit"],
            resources: [.copy("Resources/Fixtures")]
        ),
        .executableTarget(name: "ibox-probe", dependencies: ["InternetBoxKit", "LiveMetrics"]),
        .testTarget(name: "InternetBoxKitTests", dependencies: ["InternetBoxKit", "DemoRouter"]),
        .testTarget(name: "LiveMetricsTests", dependencies: ["LiveMetrics", "InternetBoxKit", "DemoRouter"]),
        .testTarget(name: "E2ETests", dependencies: ["InternetBoxKit", "DemoRouter"]),
    ],
    swiftLanguageModes: [.v6]
)
