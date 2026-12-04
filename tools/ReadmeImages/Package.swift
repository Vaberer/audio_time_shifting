// swift-tools-version: 6.0
// Renders the README images (banner and showcase, light and dark) with SwiftUI's ImageRenderer.
// The waveforms, the correlation and the shift are computed by the library itself.
// Usage from the repository root: swift run --package-path tools/ReadmeImages ReadmeImages resources
import PackageDescription

let package = Package(
    name: "ReadmeImages",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../..")],
    targets: [
        .executableTarget(name: "ReadmeImages", dependencies: [.product(name: "AudioTimeShifting", package: "audio_time_shifting")]),
    ]
)
