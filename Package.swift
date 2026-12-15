// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "FocusGate",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "FocusGate",
            path: "Sources/FocusGate"
        ),
        .testTarget(
            name: "FocusGateTests",
            dependencies: ["FocusGate"],
            path: "Tests/FocusGateTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
