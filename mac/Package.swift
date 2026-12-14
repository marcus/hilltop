// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Hilltop",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Hilltop", targets: ["Hilltop"]),
    ],
    targets: [
        // Everything testable lives in the core: helper process, models, view model and UI state.
        .target(name: "HilltopCore"),
        .executableTarget(name: "Hilltop", dependencies: ["HilltopCore"]),
        .testTarget(name: "HilltopCoreTests", dependencies: ["HilltopCore"]),
    ]
)
