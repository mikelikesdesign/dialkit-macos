// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DialkitmacOS",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .executable(name: "dialkit-demo", targets: ["DialKitDemo"]),
        .library(
            name: "DialkitmacOS",
            targets: ["DialkitmacOS"]
        ),
        .library(
            name: "DialkitmacOSInAppUI",
            targets: ["DialkitmacOSInAppUI"]
        ),
        .library(
            name: "DialkitmacOSAgent",
            targets: ["DialkitmacOSAgent"]
        ),
        .library(
            name: "DialkitmacOSCore",
            targets: ["DialkitmacOSCore"]
        ),
        .library(
            name: "DialkitmacOSProtocol",
            targets: ["DialkitmacOSProtocol"]
        ),
        .executable(
            name: "dialkit-macos",
            targets: ["DialkitmacOSApp"]
        ),
        .executable(
            name: "dialkit",
            targets: ["DialkitmacOSCLI"]
        )
    ],
    targets: [
        .target(name: "DialkitmacOSVersionUI", path: "Sources/DialKitVersionUI"),
        .executableTarget(name: "DialKitDemo", dependencies: ["DialkitmacOS", "DialkitmacOSAgent"], path: "Examples/DialKitDemo/DialKitDemo"),
        .target(
            name: "DialkitmacOSProtocol",
            path: "Sources/DialKitProtocol"
        ),
        .target(
            name: "DialkitmacOSCore",
            dependencies: ["DialkitmacOSProtocol"],
            path: "Sources/DialKitCore"
        ),
        .target(
            name: "DialkitmacOS",
            dependencies: ["DialkitmacOSCore"],
            path: "Sources/DialKit"
        ),
        .target(
            name: "DialkitmacOSInAppUI",
            dependencies: ["DialkitmacOS"],
            path: "Sources/DialKitInAppUI"
        ),
        .target(
            name: "DialkitmacOSAgent",
            dependencies: ["DialkitmacOSCore", "DialkitmacOSProtocol", "DialkitmacOSVersionUI"],
            path: "Sources/DialKitAgent"
        ),
        .executableTarget(
            name: "DialkitmacOSApp",
            dependencies: ["DialkitmacOSProtocol", "DialkitmacOSVersionUI"],
            path: "Sources/DialKitMacOSApp",
            resources: [.copy("Resources/AppIcon.icns")]
        ),
        .executableTarget(
            name: "DialkitmacOSCLI",
            path: "Sources/DialKitCLI"
        ),
        .testTarget(
            name: "DialkitmacOSProtocolTests",
            dependencies: ["DialkitmacOSProtocol"],
            path: "Tests/DialKitProtocolTests"
        ),
        .testTarget(
            name: "DialkitmacOSCoreTests",
            dependencies: ["DialkitmacOSCore"],
            path: "Tests/DialKitCoreTests"
        ),
        .testTarget(
            name: "DialkitmacOSInAppUITests",
            dependencies: ["DialkitmacOSInAppUI"],
            path: "Tests/DialKitInAppUITests"
        ),
        .testTarget(
            name: "DialkitmacOSAppTests",
            dependencies: ["DialkitmacOSApp", "DialkitmacOSAgent", "DialkitmacOSCore", "DialkitmacOSProtocol"],
            path: "Tests/DialKitMacOSAppTests"
        ),
        .testTarget(
            name: "DialkitmacOSAgentTests",
            dependencies: ["DialkitmacOSAgent", "DialkitmacOSCore", "DialkitmacOSProtocol"],
            path: "Tests/DialKitAgentTests"
        ),
        .testTarget(
            name: "DialkitmacOSCLITests",
            dependencies: ["DialkitmacOSCLI"],
            path: "Tests/DialKitCLITests"
        )
    ]
)
