// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Auralis",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "Auralis",
            targets: ["Auralis"]
        )
    ],
    targets: [
        .executableTarget(
            name: "Auralis",
            path: "Sources/Auralis",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("WebKit"),
                .linkedFramework("MediaPlayer"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Charts"),
                .linkedFramework("Combine"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Accelerate"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Network")
            ]
        ),
        .testTarget(
            name: "AuralisTests",
            dependencies: ["Auralis"],
            path: "Tests/AuralisTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
