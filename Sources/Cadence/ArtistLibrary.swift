import Music
import Playback
import SwiftUI

enum ArtistLimit: Int, CaseIterable {
  case fifty = 50
  case hundred = 100

  var title: LocalizedStringKey {
    switch self {
    case .fifty: "Top 50"
    case .hundred: "Top 100"
    }
  }
}

@MainActor @Observable final class ArtistLibrary {
  enum Action {
    case play
    case enqueue(Player.QueuePosition)

    @MainActor func revision(in player: Player) -> UUID {
      switch self {
      case .play: player.generation
      case .enqueue: player.queueID
      }
    }
  }

  struct Selection: Equatable {
    let artist: Browse
    let limit: ArtistLimit
  }

  private(set) var selection: Selection?
  var message: String?
  @ObservationIgnored private var loading: Task<Void, Never>?
  @ObservationIgnored private var saved: (Browse, ArtistSongs)?

  func discardCachedSongs() { saved = nil }

  func reset() {
    loading?.cancel()
    loading = nil
    selection = nil
    discardCachedSongs()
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

  func perform(
    _ action: Action, limit: ArtistLimit, by artist: CollectionLink, in workspace: Workspace
  ) {
    guard selection == nil else { return }
    selection = Selection(artist: artist.browse, limit: limit)
    let player = workspace.player
    let original = action.revision(in: player)
    loading = Task { [weak self, weak workspace] in
      guard let self, let workspace else { return }
      defer {
        if !Task.isCancelled {
          selection = nil
          loading = nil
        }
      }
      do {
        var list = try await songs(for: artist, in: workspace)
        while list.hasMoreRanked && list.rankedCount < limit.rawValue {
          try await list.loadNext(using: player.client)
        }
        try Task.checkCancellation()
        guard action.revision(in: player) == original else { return }
        remember(list, for: artist)
        let count = min(limit.rawValue, list.rankedCount)
        guard count > 0 else {
          throw MusicError.unavailable(String(interface: "No top songs available."))
        }
        let tracks = Array(list.tracks.prefix(count))
        switch action {
        case .play:
          player.shuffle = false
          if player.loop == .track { player.loop = .off }
          player.play(tracks)
        case .enqueue(let position):
          workspace.enqueue(tracks, at: position)
        }
      } catch {
        if !Task.isCancelled && action.revision(in: player) == original {
          message = error.localizedDescription
        }
      }
    }
  }
}
