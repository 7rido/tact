// swift-tools-version:5.9
// Antdrive Helper: the "eyes and hands" process for Antdrive, in Swift.
// Same JSON-lines protocol as the Rust starter (see Protocol.swift).
import PackageDescription

let package = Package(
    name: "AntdriveHelper",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "antdrive-helper",
            path: "Sources/AntdriveHelper",
            linkerSettings: [
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("CoreImage"),
                .linkedFramework("ImageIO"),
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Speech"),
            ]
        ),
        // Tact.app's own program: the page in a window, with what the Claude desktop app used to supply.
        .executableTarget(
            name: "tact",
            path: "Sources/TactApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("WebKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("UserNotifications"),
            ]
        )
    ]
)
