// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Hilltop",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Hilltop", targets: ["Hilltop"]),
        .executable(name: "HilltopUpdate", targets: ["HilltopUpdate"]),
        .executable(name: "HilltopShare", targets: ["HilltopShare"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0"),
    ],
    targets: [
        // Views and their model. Everything testable lives here.
        // The packaging script ships Art and Sounds. A SwiftPM resource bundle would put
        // the path of the build folder inside the app.
        .target(name: "HilltopMeet", exclude: ["Art", "Sounds"]),
        // Background updates. The only code that knows about Sparkle.
        .target(name: "HilltopUpdating", dependencies: ["HilltopMeet", .product(name: "Sparkle", package: "Sparkle")]),
        .executableTarget(name: "Hilltop", dependencies: ["HilltopMeet", "HilltopUpdating"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "HilltopUpdate"),
        // Share to Hilltop. scripts/mac-share.sh makes an extension of it.
        .executableTarget(name: "HilltopShare", dependencies: ["HilltopMeet"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain", "-Xlinker", "-application_extension"])]),
        .executableTarget(name: "HilltopProofs", dependencies: ["HilltopMeet"]),
        .testTarget(name: "HilltopMeetTests", dependencies: ["HilltopMeet"]),
    ]
)
