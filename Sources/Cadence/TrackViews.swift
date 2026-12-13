import Music
import Playback
import SwiftUI

func timeString(_ seconds: Int) -> String {
  let seconds = max(0, seconds)
  if seconds >= 3600 {
    return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
  }
  return String(format: "%d:%02d", seconds / 60, seconds % 60)
}

struct Heart: View {
  @Environment(\.palette) private var palette
  @Environment(Player.self) private var player
  let track: Track

  var body: some View {
    let liked = player.library.likes(track)
    Button {
      player.library.toggle(track)
    } label: {
      Image(systemName: liked ? "heart.fill" : "heart")
        .foregroundStyle(liked ? palette.accent : Color.secondary)
        .frame(width: 22, height: 26)
    }
    .buttonStyle(.plain)
    .help(liked ? "Remove from Mac Favorites" : "Add to Mac Favorites")
    .accessibilityLabel(liked ? "Remove from Mac Favorites" : "Add to Mac Favorites")
  }
}

struct TrackMenu: View {
  @Environment(Workspace.self) private var workspace
  @Environment(Player.self) private var player
  let track: Track

  var body: some View {
    Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
      player.enqueue(track, next: true)
    }
    Button("Add to Queue", systemImage: "text.append") { player.enqueue(track) }
    Button {
      player.library.toggle(track)
    } label: {
      if player.library.likes(track) {
        Label("Remove from Mac Favorites", systemImage: "heart.slash")
      } else {
        Label("Add to Mac Favorites", systemImage: "heart")
      }
    }
    if workspace.account.connected {
      Divider()
      AccountTrackActions(track: track)
        .disabled(workspace.editor.busy)
    }
    Divider()
    Button("Song Radio", systemImage: "dot.radiowaves.left.and.right") {
      workspace.visit(.music(.radio(track)))
    }
    Button("Related Music", systemImage: "square.stack.3d.up") {
      workspace.visit(.music(.related(track)))
    }
    if let artist = track.artistLink {
      Button("Go to Artist", systemImage: "person.crop.circle") { workspace.show(artist) }
    }
    if let album = track.albumLink {
      Button("Go to Album", systemImage: "square.stack") { workspace.show(album) }
    }
    if let url = track.shareURL {
      Button("Open in YouTube Music", systemImage: "play.rectangle") {
        workspace.openMusic(url)
      }
      Button("Copy Link", systemImage: "link") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
      }
    }
  }
}

struct TrackRow: View {
  @Environment(Workspace.self) private var workspace
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.palette) private var palette
  @Environment(Player.self) private var player
  let track: Track
  var compact = false
  var queueIndex: Int?
  var showDuration = false
  let action: () -> Void
  @State private var hovered = false
  @State private var menuCreated = false

  @ViewBuilder private var menu: some View {
    if let queueIndex {
      Button("Move Up", systemImage: "arrow.up") { player.move(queueIndex, .up) }
        .disabled(!player.canMove(queueIndex, .up))
      Button("Move Down", systemImage: "arrow.down") { player.move(queueIndex, .down) }
        .disabled(!player.canMove(queueIndex, .down))
      if player.index != queueIndex {
        Button("Remove from Queue", systemImage: "minus.circle") { player.remove(queueIndex) }
      }
      Divider()
    }
    TrackMenu(track: track)
  }

  var body: some View {
    let current = queueIndex.map { $0 == player.index } ?? (player.current?.id == track.id)
    let size: CGFloat = compact ? 48 : 46
    HStack(spacing: 6) {
      Button(action: action) {
        HStack(spacing: 11) {
          Artwork(
            url: track.artwork, size: size, showNote: !hovered && !current, deferLoading: true
          )
          .overlay {
            if hovered || current {
              RoundedRectangle(cornerRadius: min(palette.theme.radius, size * 0.19))
                .fill(.black.opacity(0.4))
              if current && player.phase.waiting && !hovered {
                ProgressView().controlSize(.small).colorScheme(.dark)
              } else {
                Image(systemName: current && player.active ? "pause.fill" : "play.fill")
                  .foregroundStyle(.white)
              }
            }
          }
          VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: track.title).font(.system(size: 14, weight: .medium))
              .foregroundStyle(current ? palette.accent : Color.primary)
            Text(verbatim: track.artist).font(.system(size: 12)).foregroundStyle(.secondary)
          }
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
          if !compact {
            if let album = track.album {
              Text(verbatim: album).font(.callout).foregroundStyle(.secondary)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
          }
          if !compact || showDuration, let length = track.duration {
            Text(timeString(length)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
          }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help(current && player.active ? "Pause" : "Play")
      if !compact { Heart(track: track) }
      Group {
        if menuCreated || workspace.keyboardNavigation || voiceOver {
          Menu {
            menu
          } label: {
            icon
          }
          .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
          .tint(.secondary).accessibilityLabel("More")
        } else {
          icon.accessibilityHidden(true)
        }
      }
      .frame(width: 24, height: 28)
      .opacity(hovered || !compact ? 1 : 0.45)
    }
    .padding(.horizontal, 7)
    .frame(height: size + 12)
    .background(
      current
        ? palette.accent.opacity(hovered ? 0.12 : 0.07)
        : (hovered ? Color.primary.opacity(0.055) : .clear), in: RoundedRectangle(cornerRadius: 10)
    )
    .onHover { inside in
      hovered = inside
      // Keep the native menu alive when the pointer moves into its pop-up.
      if inside { menuCreated = true }
    }
    .contextMenu { menu }
  }

  private var icon: some View {
    Image(systemName: "ellipsis").frame(width: 20, height: 28)
      .contentShape(Rectangle()).foregroundStyle(.secondary)
  }
}

struct TrackList: View {
  @Environment(Player.self) private var player
  let tracks: [Track]
  var numbered = false

  var body: some View {
    LazyVStack(spacing: 1) {
      ForEach(tracks.indices, id: \.self) { offset in
        HStack(spacing: 4) {
          if numbered {
            Text(verbatim: String(offset + 1)).monospacedDigit()
              .foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
          }
          TrackRow(track: tracks[offset]) {
            player.activate(tracks, at: offset)
          }
        }
        if offset != tracks.indices.last {
          Divider().padding(.leading, numbered ? 104 : 64)
        }
      }
    }
  }
}

struct PlayActions: View {
  @Environment(Workspace.self) private var workspace
  @Environment(Player.self) private var player
  let tracks: [Track]
  var body: some View {
    HStack(spacing: 8) {
      Button {
        player.shuffle = false
        player.play(tracks)
      } label: {
        Label("Play", systemImage: "play.fill")
      }
      .actionButton(prominent: true)
      Button {
        if let start = tracks.indices.randomElement() {
          player.shuffle = true
          player.play(tracks, at: start)
        }
      } label: {
        Label("Shuffle", systemImage: "shuffle")
      }
      .actionButton()
      if !player.queue.isEmpty {
        Menu {
          QueueOptions { workspace.enqueue(tracks, at: $0) }
        } label: {
          Label("Queue Options", systemImage: "text.badge.plus")
        }
        .menuStyle(.button).menuIndicator(.hidden)
        .iconButton().help("Queue Options")
      }
    }
    .disabled(tracks.isEmpty)
  }
}

struct PersonalTracks: View {
  @Environment(\.palette) private var palette
  @Environment(Workspace.self) private var workspace
  let favorites: Bool
  @Binding var source: TrackSource

  var body: some View {
    let connected = workspace.account.connected
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Text(favorites ? "Liked Songs" : "Recently Played").font(palette.theme.heading)
          .layoutPriority(1)
        Spacer()
        if connected {
          NavigationTabs(title: "Library", selection: $source, options: [.youtubeMusic, .mac]) {
            $0 == .youtubeMusic ? Text(verbatim: "YouTube Music") : Text("On This Mac")
          }
        }
      }
      if connected && source == .youtubeMusic {
        let feed: LibraryFeed = favorites ? .likes : .history
        LibraryFeedView(source: feed).id(feed).id(workspace.reload)
      } else {
        LocalTracks(favorites: favorites)
      }
    }
    .padding(.horizontal, 28).padding(.top, 24)
  }
}

private struct LocalTracks: View {
  @Environment(Player.self) private var player
  let favorites: Bool
  @State private var confirm = false

  var body: some View {
    let tracks = favorites ? player.library.likes : player.library.history
    if tracks.isEmpty {
      if favorites {
        ContentUnavailableView(
          "No liked songs", systemImage: "heart",
          description: Text("Click the heart on a song to save it here."))
      } else {
        ContentUnavailableView("No listening history", systemImage: "clock.arrow.circlepath")
      }
    } else {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          PlayActions(tracks: tracks)
          Spacer()
          if !favorites {
            Button("Clear History", systemImage: "trash") { confirm = true }
              .iconButton().help("Clear History")
              .confirmationDialog("Clear listening history on this Mac?", isPresented: $confirm) {
                Button("Clear History", role: .destructive) { player.library.clearHistory() }
              }
          }
        }
        TrackTable(tracks: tracks)
      }
    }
  }
}
