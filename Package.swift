// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LeanBattery",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LeanBatteryCore", targets: ["LeanBatteryCore"]),
        .executable(name: "LeanBattery", targets: ["LeanBattery"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        .target(
            name: "LeanBatteryCore",
            linkerSettings: [
                .linkedFramework("IOKit"),
            ]
        ),
        .executableTarget(
            name: "LeanBattery",
            dependencies: [
                "LeanBatteryCore",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications"),
            ]
        ),
        .testTarget(
            name: "LeanBatteryCoreTests",
            dependencies: ["LeanBatteryCore"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
