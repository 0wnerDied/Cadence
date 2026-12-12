import Music
import SwiftUI

enum ArtistLimit: Int, CaseIterable {
  case fifty = 50
  case hundred = 100

  var title: LocalizedStringKey {
    switch self {
    case .fifty: "Play Top 50"
    case .hundred: "Play Top 100"
    }
  }
}

@MainActor @Observable final class ArtistLibrary {
  struct Selection: Equatable {
    let artist: Browse
    let limit: ArtistLimit
  }

  private(set) var selection: Selection?
  var message: String?
  @ObservationIgnored private var playing: Task<Void, Never>?
  @ObservationIgnored private var saved: (Browse, ArtistSongs)?

  func reset() {
    playing?.cancel()
    playing = nil
    selection = nil
    saved = nil
    message = nil
  }

  func songs(for artist: CollectionLink, in workspace: Workspace) async throws -> ArtistSongs {
    if let (browse, list) = saved, browse == artist.browse { return list }
    let page = try await workspace.page(for: .collection(artist))
    return ArtistSongs(page: page)
  }

  func remember(_ list: ArtistSongs, for artist: CollectionLink) {
    if let (id, existing) = saved, id == artist.browse, existing.tracks.count > list.tracks.count {
      return
    }
    saved = (artist.browse, list)
  }

  func play(_ limit: ArtistLimit, by artist: CollectionLink, in workspace: Workspace) {
    playing?.cancel()
    selection = Selection(artist: artist.browse, limit: limit)
    let player = workspace.player
    let original = player.generation
    playing = Task { [weak self, weak workspace] in
      guard let self, let workspace else { return }
      defer {
        if !Task.isCancelled {
          selection = nil
          playing = nil
        }
      }
      do {
        var list = try await songs(for: artist, in: workspace)
        while list.hasMoreRanked && list.rankedCount < limit.rawValue {
          try await list.loadNext(using: player.client)
        }
        try Task.checkCancellation()
        guard player.generation == original else { return }
        remember(list, for: artist)
        let count = min(limit.rawValue, list.rankedCount)
        guard count > 0 else {
          throw MusicError.unavailable(String(localized: "No top songs available."))
        }
        player.shuffle = false
        if player.loop == .track { player.loop = .off }
        player.play(Array(list.tracks.prefix(count)))
      } catch {
        if !Task.isCancelled && player.generation == original {
          message = error.localizedDescription
        }
      }
    }
  }
}
