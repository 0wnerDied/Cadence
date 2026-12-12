import Foundation
import Music

@MainActor final class UpcomingTrack {
  private var id: String?
  private var lookup: Task<Void, Never>?
  private var loader: MediaLoader?

  func prepare(_ track: Track, using client: MusicClient) {
    guard id != track.id else { return }
    cancel()
    id = track.id
    lookup = Task { [weak self] in
      guard let stream = try? await client.stream(for: track),
        !Task.isCancelled, let self, id == track.id
      else { return }
      let media = MediaLoader(stream: stream)
      loader = media
      media.prepare()
    }
  }

  func take(for track: Track) -> MediaLoader? {
    guard id == track.id else { return nil }
    let ready = loader
    loader = nil
    cancel()
    return ready
  }

  func cancel() {
    guard id != nil else { return }
    id = nil
    lookup?.cancel()
    lookup = nil
    loader?.stop()
    loader = nil
  }
}
