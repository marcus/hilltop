// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Hilltop",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Hilltop", targets: ["Hilltop"]),
        .executable(name: "HilltopUpdate", targets: ["HilltopUpdate"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0"),
    ],
    targets: [
        // Everything testable lives in the core: helper process, models, view model and UI state.
        .target(name: "HilltopCore"),
        .executableTarget(name: "Hilltop", dependencies: ["HilltopCore", .product(name: "Sparkle", package: "Sparkle")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "HilltopUpdate", dependencies: ["HilltopCore"]),
        .testTarget(name: "HilltopCoreTests", dependencies: ["HilltopCore"]),
    ]
)
