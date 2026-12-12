import Music
import Playback
import SwiftUI

struct ArtistActions: View {
  @Environment(Workspace.self) private var workspace
  @Environment(\.palette) private var palette
  let artist: CollectionLink

  var body: some View {
    HStack(spacing: 9) {
      ForEach(ArtistLimit.allCases, id: \.self) { limit in
        let busy = workspace.artists.selection == .init(artist: artist.browse, limit: limit)
        Button {
          workspace.artists.play(limit, by: artist, in: workspace)
        } label: {
          HStack(spacing: 6) {
            if busy {
              ProgressView().controlSize(.mini)
            } else {
              Image(systemName: "play.fill").imageScale(.small)
            }
            Text(limit.title)
          }
          .font(.system(size: 13, weight: .semibold))
          .padding(.horizontal, 13).frame(height: 32)
          .foregroundStyle(limit == .fifty ? palette.onAccent : .primary)
          .background(
            limit == .fifty ? palette.accent : Color.primary.opacity(0.075), in: Capsule()
          )
          .contentShape(Capsule())
        }
        .disabled(busy)
      }
      Button {
        workspace.visit(.artistSongs(artist))
      } label: {
        HStack(spacing: 4) {
          Text("All Songs")
          Image(systemName: "chevron.right").imageScale(.small)
        }
        .font(.system(size: 13, weight: .semibold))
        .padding(.horizontal, 6).frame(height: 32).contentShape(Rectangle())
      }
      .foregroundStyle(palette.accent)
    }
    .buttonStyle(.plain).fixedSize()
  }
}

struct SearchArtist: View {
  @Environment(Workspace.self) private var workspace
  @State private var photo: URL?
  let artist: CollectionLink

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 16) {
        identity.fixedSize()
        Spacer()
        ArtistActions(artist: artist)
      }
      VStack(alignment: .leading, spacing: 14) {
        identity
        ArtistActions(artist: artist)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .task(id: artist.browse) {
      if artist.artwork == nil {
        photo = try? await workspace.page(for: .collection(artist)).artwork
      }
    }
  }

  private var identity: some View {
    Button {
      workspace.show(artist)
    } label: {
      HStack(spacing: 16) {
        Artwork(url: artist.artwork ?? photo, size: 78, kind: .artist)
        VStack(alignment: .leading, spacing: 4) {
          Text("Artist").font(.callout).foregroundStyle(.secondary)
          HStack(spacing: 6) {
            Text(verbatim: artist.title).font(.title2.bold()).lineLimit(1)
            Image(systemName: "chevron.right").font(.body.bold()).foregroundStyle(.secondary)
          }
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help("Go to Artist")
  }
}

struct ArtistSongList: View {
  @Environment(Workspace.self) private var workspace
  let artist: CollectionLink
  @State private var list: ArtistSongs?
  @State private var batch = 0
  @State private var loading = true
  @State private var error: String?

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 20) {
        HStack {
          VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: artist.title).lineLimit(1).foregroundStyle(.secondary)
            Text("All Songs").font(.largeTitle.bold())
          }
          Spacer()
          if let list, !list.tracks.isEmpty { PlayActions(tracks: list.tracks) }
        }
        if let list, !list.tracks.isEmpty {
          TrackList(tracks: list.tracks, numbered: true)
        }
        if let error {
          VStack(spacing: 10) {
            Text(verbatim: error).foregroundStyle(.secondary)
            Button("Retry") { batch += 1 }
          }.frame(maxWidth: .infinity)
        } else if loading {
          ProgressView().controlSize(.small).frame(maxWidth: .infinity)
        } else if list?.hasMore == true {
          Color.clear.frame(height: 1).id(batch).onAppear { batch += 1 }
        } else if list?.tracks.isEmpty == true {
          ContentUnavailableView("No songs found", systemImage: "music.note.list")
        }
      }.padding(.horizontal, 28).padding(.vertical, 24)
    }
    .task(id: batch) {
      loading = true
      error = nil
      defer { if !Task.isCancelled { loading = false } }
      do {
        if list == nil {
          let initial = try await workspace.artists.songs(for: artist, in: workspace)
          try Task.checkCancellation()
          list = initial
          if !initial.tracks.isEmpty { return }
        }
        guard var updated = list else { return }
        let before = updated.tracks.count
        while updated.hasMore {
          try await updated.loadNext(using: workspace.player.client)
          try Task.checkCancellation()
          list = updated
          workspace.artists.remember(updated, for: artist)
          if updated.tracks.count > before { break }
        }
      } catch {
        if !Task.isCancelled { self.error = error.localizedDescription }
      }
    }
  }
}
