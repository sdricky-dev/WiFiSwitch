// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WiFiSwitch",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "WiFiSwitch", targets: ["WiFiSwitch"]),
        .executable(name: "wifiswitch-helper", targets: ["WiFiSwitchHelper"]),
        .library(name: "WiFiSwitchCore", targets: ["WiFiSwitchCore"]),
        .executable(name: "WiFiSwitchSelfTest", targets: ["WiFiSwitchSelfTest"]),
    ],
    targets: [
        .target(
            name: "WiFiSwitchCore",
            path: "Sources/WiFiSwitchCore"
        ),
        .executableTarget(
            name: "WiFiSwitchHelper",
            dependencies: ["WiFiSwitchCore"],
            path: "Sources/WiFiSwitchHelper"
        ),
        .executableTarget(
            name: "WiFiSwitch",
            dependencies: ["WiFiSwitchCore"],
            path: "Sources/WiFiSwitch"
        ),
        .executableTarget(
            name: "WiFiSwitchSelfTest",
            dependencies: ["WiFiSwitchCore"],
            path: "Sources/WiFiSwitchSelfTest"
        ),
    ]
)
