// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "Cadence",
  platforms: [.macOS(.v14)],
  dependencies: [
    .package(url: "https://github.com/jpsim/Yams.git", from: "6.3.0"),
    .package(url: "https://github.com/alexeichhorn/YouTubeKit.git", exact: "0.4.12"),
  ],
  targets: [
    .target(name: "Music", dependencies: ["Yams"]),
    .target(name: "Playback", dependencies: ["Music"]),
    .executableTarget(name: "Cadence", dependencies: ["Music", "Playback"]),
    .executableTarget(name: "CadenceAudio", dependencies: ["YouTubeKit"]),
    .testTarget(name: "MusicTests", dependencies: ["Music", "Playback"]),
  ]
)
