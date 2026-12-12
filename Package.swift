// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "Cadence",
  platforms: [.macOS(.v14)],
  targets: [
    .target(name: "Music"),
    .testTarget(name: "MusicTests", dependencies: ["Music"]),
  ]
)
