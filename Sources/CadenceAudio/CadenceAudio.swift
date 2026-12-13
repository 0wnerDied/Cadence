import Foundation
import YouTubeKit

// This short-lived process keeps stream discovery and its JavaScript heap
// out of the player. Only a public track ID enters, never account data.
@main struct CadenceAudio {
  static func main() async {
    guard CommandLine.arguments.count == 2 else { return }
    let id = CommandLine.arguments[1]
    guard id.utf8.count == 11,
      id.utf8.allSatisfy({
        switch $0 {
        case 45, 48...57, 65...90, 95, 97...122: true
        default: false
        }
      })
    else { return }

    alarm(40)
    await resolve(id)
  }

  private static func resolve(_ id: String) async {
    do {
      let media = YouTube(videoID: id, methods: [.local])
      let audio = try await media.streams.filterAudioOnly()
        .filter { $0.fileExtension == .m4a && $0.isNativelyPlayable }
        .highestAudioBitrateStream()
      guard let audio else { return }
      try await audio.waitUntilAvailable()
      let url = audio.url
      guard url.absoluteString.utf8.count <= 8192 else { return }
      try FileHandle.standardOutput.write(contentsOf: Data(url.absoluteString.utf8))
    } catch {
      // The parent treats an empty pipe as an unavailable audio source.
    }
  }
}
