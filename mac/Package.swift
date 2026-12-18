// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Hilltop",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Hilltop", targets: ["Hilltop"]),
        .executable(name: "HilltopUpdate", targets: ["HilltopUpdate"]),
        .executable(name: "HilltopNext", targets: ["HilltopNext"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0"),
    ],
    targets: [
        // Everything testable lives in the core: helper process, models, view model and UI state.
        .target(name: "HilltopCore"),
        .executableTarget(name: "Hilltop", dependencies: ["HilltopCore", "HilltopInstall", "HilltopUpdating"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "HilltopUpdate", dependencies: ["HilltopInstall"]),
        // How this copy was installed and how it may be updated. No views and no Sparkle, so the command can use it.
        .target(name: "HilltopInstall"),
        // Update checks, shared by the current app and the next one.
        .target(name: "HilltopUpdating", dependencies: ["HilltopInstall", .product(name: "Sparkle", package: "Sparkle")]),
        // The next app, built beside the current one until it takes over. HilltopMeet holds its views and model.
        .target(name: "HilltopMeet"),
        .executableTarget(name: "HilltopNext", dependencies: ["HilltopMeet", "HilltopUpdating"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "HilltopProofs", dependencies: ["HilltopMeet"]),
        .testTarget(name: "HilltopMeetTests", dependencies: ["HilltopMeet"]),
        .testTarget(name: "HilltopInstallTests", dependencies: ["HilltopInstall"]),
        .testTarget(name: "HilltopCoreTests", dependencies: ["HilltopCore"]),
    ]
)
