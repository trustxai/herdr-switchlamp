// swift-tools-version:5.9
// Switchlamp: a floating macOS window with every herdr agent, in Switchboard's priority order.
import PackageDescription

let package = Package(
    name: "Switchlamp",
    platforms: [.macOS(.v13)],
    targets: [
        // Everything that can be tested without a window: the stream, the document, the rows.
        .target(name: "SwitchlampCore", path: "Sources/SwitchlampCore"),
        // The AppKit shell: the panel, the hotkey, the Switchboard child process.
        .executableTarget(name: "Switchlamp", dependencies: ["SwitchlampCore"], path: "Sources/Switchlamp"),
        .testTarget(
            name: "SwitchlampCoreTests",
            dependencies: ["SwitchlampCore"],
            path: "Tests/SwitchlampCoreTests",
            resources: [.copy("Fixtures")]
        ),
    ]
)
