// swift-tools-version: 6.0
import PackageDescription

// Separate from the app so shipping builds never resolve the model runner.
let package = Package(
    name: "LGTVTear",
    platforms: [.macOS(.v15)],
    dependencies: [.package(url: "https://github.com/anomalyco/tear", exact: "0.4.0")],
    targets: [
        .executableTarget(name: "LGTVTear", dependencies: [.product(name: "TearHost", package: "tear")], path: "Host")
    ]
)
