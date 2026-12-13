import Foundation
import YouTubeKit

// Establish TLS on the public service origins. Never follow the landing
// page into another origin or send a song ID as part of a warm-up.
private final class Warmup: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) { completionHandler(nil) }

  static func connect() async {
    await withTaskGroup(of: Void.self) { group in
      for host in ["https://www.youtube.com/", "https://youtube.com/"] {
        group.addTask {
          guard let url = URL(string: host) else { return }
          var request = URLRequest(url: url, timeoutInterval: 8)
          request.httpMethod = "HEAD"
          request.httpShouldHandleCookies = false
          _ = try? await URLSession.shared.data(for: request, delegate: Warmup())
        }
      }
    }
  }
}

@main struct CadenceAudio {
  static func main() async {
    guard isatty(STDIN_FILENO) == 0 else { return }
    alarm(70)
    let warmup = Task.detached { await Warmup.connect() }
    while let id = readLine() {
      guard id.utf8.count == 11,
        id.utf8.allSatisfy({
          switch $0 {
          case 45, 48...57, 65...90, 95, 97...122: true
          default: false
          }
        })
      else { return }
      alarm(45)
      await warmup.value
      let address = await resolve(id) ?? ""
      do { try FileHandle.standardOutput.write(contentsOf: Data((address + "\n").utf8)) } catch {
        return
      }
      alarm(20)
    }
  }

  private static func resolve(_ id: String) async -> String? {
    do {
      let media = YouTube(videoID: id, methods: [.local])
      let audio = try await media.streams.filterAudioOnly()
        .filter { $0.fileExtension == .m4a && $0.isNativelyPlayable }
        .highestAudioBitrateStream()
      guard let audio else { return nil }
      try await audio.waitUntilAvailable()
      let value = audio.url.absoluteString
      return value.utf8.count <= 8192 ? value : nil
    } catch { return nil }
  }
}
