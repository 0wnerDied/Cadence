// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "Cadence",
  platforms: [.macOS(.v14)],
  targets: [
    .target(name: "Music"),
    .target(name: "Playback", dependencies: ["Music"]),
    .executableTarget(name: "Cadence", dependencies: ["Music", "Playback"]),
    .testTarget(name: "MusicTests", dependencies: ["Music", "Playback"]),
  ]
)
