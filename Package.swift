// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AudioTimeShifting",
    platforms: [
        .iOS(.v16),
        .macOS(.v13),
        .tvOS(.v16),
        .visionOS(.v1),
    ],
    products: [
        .library(name: "AudioTimeShifting", targets: ["AudioTimeShifting"]),
        .executable(name: "audio-time-shift", targets: ["audio-time-shift"]),
    ],
    targets: [
        .target(name: "AudioTimeShifting"),
        .executableTarget(
            name: "audio-time-shift",
            dependencies: ["AudioTimeShifting"]
        ),
        .testTarget(
            name: "AudioTimeShiftingTests",
            dependencies: ["AudioTimeShifting"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
