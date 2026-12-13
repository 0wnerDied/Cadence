import Music
import Playback
import SwiftUI

struct ArtistActions: View {
  @Environment(Workspace.self) private var workspace
  let artist: CollectionLink

  var body: some View {
    HStack(spacing: 9) {
      ForEach(ArtistLimit.allCases, id: \.self) { limit in
        TopSongsButton(artist: artist, limit: limit)
      }
      Button {
        workspace.visit(.artistSongs(artist))
      } label: {
        HStack(spacing: 4) {
          Text("All Songs")
          Image(systemName: "chevron.right").imageScale(.small)
        }
      }
      .actionButton()
    }
    .fixedSize()
  }
}

private struct TopSongsButton: View {
  @Environment(Workspace.self) private var workspace
  @Environment(Player.self) private var player
  @Environment(\.palette) private var palette
  let artist: CollectionLink
  let limit: ArtistLimit

  private func perform(_ action: ArtistLibrary.Action) {
    workspace.artists.perform(action, limit: limit, by: artist, in: workspace)
  }

  var body: some View {
    let empty = player.queue.isEmpty
    let prominent = limit == .fifty
    let foreground = prominent ? palette.onAction : Color.primary
    let hint: LocalizedStringKey = empty ? "Play" : "Add to End of Queue"
    let selection = workspace.artists.selection
    let busy = selection == .init(artist: artist.browse, limit: limit)
    let height: CGFloat = palette.theme == .apple ? 32 : 36
    HStack(spacing: 0) {
      Button {
        perform(empty ? .play : .enqueue(.end))
      } label: {
        HStack(spacing: 6) {
          if busy {
            ProgressView().controlSize(.mini)
          } else {
            Image(systemName: empty ? "play.fill" : "plus").imageScale(.small)
          }
          Text(limit.title)
        }
        .padding(.leading, 14).padding(.trailing, empty ? 14 : 10)
        .frame(height: height).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help(hint)
      .accessibilityLabel(limit.title)
      .accessibilityHint(hint)
      if !empty {
        Rectangle().fill(.foreground).opacity(0.28).frame(width: 1, height: 14)
        Menu {
          QueueOptions { perform(.enqueue($0)) }
          Divider()
          Button("Replace Queue and Play", systemImage: "play.fill") { perform(.play) }
        } label: {
          Image(systemName: "chevron.down")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(foreground)
            .frame(width: height + 2, height: height)
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .tint(foreground)
        .accessibilityLabel(limit.title)
        .accessibilityHint("Queue Options")
        .help("Queue Options")
      }
    }
    .font(.body.weight(palette.theme == .spotify ? .bold : .medium))
    .foregroundStyle(foreground)
    .controlSurface(prominent ? .prominent : .secondary)
    .disabled(selection != nil)
    .opacity(selection != nil && !busy ? 0.55 : 1)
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
  @Environment(\.palette) private var palette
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
            Text("All Songs").font(palette.theme.heading)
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
            Button("Retry") { batch += 1 }.actionButton()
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
