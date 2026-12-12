import Music
import Playback
import SwiftUI

struct CollectionHeader<Actions: View>: View {
  @Environment(Workspace.self) private var workspace
  let link: CollectionLink
  var artwork: URL?
  var subtitle: String?
  @ViewBuilder let actions: () -> Actions

  var body: some View {
    let layout =
      link.isArtist && workspace.panel != nil
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
      : AnyLayout(HStackLayout(spacing: 22))
    layout {
      if let image = artwork ?? link.artwork {
        Artwork(url: image, size: 168, kind: link.isArtist ? .artist : .cover)
      }
      VStack(alignment: .leading, spacing: 10) {
        Text(verbatim: link.title).font(.largeTitle.bold()).lineLimit(2)
        let detail = subtitle ?? link.subtitle
        if !detail.isEmpty {
          Text(verbatim: detail).foregroundStyle(.secondary).lineLimit(2)
        }
        actions().padding(.top, 6)
      }
    }
  }
}

struct CollectionTile: View {
  @Environment(\.palette) private var palette
  @Environment(Workspace.self) private var workspace
  let link: CollectionLink
  let size: CGFloat
  @State private var hover = false

  var body: some View {
    Button {
      workspace.show(link)
    } label: {
      VStack(alignment: link.isArtist ? .center : .leading, spacing: 0) {
        Artwork(url: link.artwork, size: size, kind: link.isArtist ? .artist : .cover)
          .opacity(hover ? 0.82 : 1)
          .padding(.bottom, 11)
        Text(verbatim: link.title).font(
          .system(size: 14, weight: palette.theme == .spotify ? .bold : .semibold)
        ).lineLimit(1)
        Text(verbatim: link.subtitle).foregroundStyle(.secondary).font(.callout).lineLimit(1)
          .padding(.top, 4)
      }
      .frame(width: size, alignment: link.isArtist ? .center : .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hover = $0 }
    .help(link.title)
    .contextMenu {
      if let url = link.playlistURL {
        Button("Open in YouTube Music", systemImage: "play.rectangle") { workspace.openMusic(url) }
      }
    }
  }
}

struct ShelfView: View, Equatable {
  private nonisolated var visibleColumns: Int {
    switch shelf.content {
    case .tracks: max(1, Int((width + 14) / 316))
    case .collections: max(1, Int((width + 16) / 210))
    case .navigation: max(1, Int(width / 180))
    }
  }

  nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
    guard lhs.full == rhs.full, lhs.shelf.title == rhs.shelf.title,
      lhs.shelf.more == rhs.shelf.more, lhs.featured == rhs.featured
    else { return false }
    switch (lhs.shelf.content, rhs.shelf.content) {
    case (.tracks(let a), .tracks(let b)):
      return (lhs.full || lhs.visibleColumns == rhs.visibleColumns) && a == b
    case (.collections(let a), .collections(let b)):
      return (lhs.full ? lhs.width == rhs.width : lhs.visibleColumns == rhs.visibleColumns)
        && a == b
    case (.navigation(let a), .navigation(let b)): return a == b
    default: return false
    }
  }

  @Environment(\.palette) private var palette
  @Environment(Player.self) private var player
  @Environment(Workspace.self) private var workspace
  let shelf: Shelf
  let width: CGFloat
  var full = false
  var featured: Browse?
  @State private var position: Int?

  var body: some View {
    switch shelf.content {
    case .navigation(let links):
      VStack(alignment: .leading, spacing: 12) {
        if !shelf.title.isEmpty { header(count: 0, visible: 0) }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 156), spacing: 10)], spacing: 10) {
          ForEach(links, id: \.browse) { link in
            Button {
              workspace.show(link)
            } label: {
              HStack(spacing: 8) {
                Text(verbatim: link.title).font(.headline).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(
                  .secondary)
              }
              .padding(.horizontal, 14).frame(height: 44)
              .background(
                Color.primary.opacity(0.055),
                in: RoundedRectangle(cornerRadius: palette.theme.radius)
              )
              .contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
        }
      }
    case .tracks(let tracks):
      if full {
        TrackList(tracks: tracks)
      } else {
        let columns = visibleColumns
        let rows = max(1, min(3, tracks.count))
        let groups = (tracks.count + rows - 1) / rows
        let slot: CGFloat = 302
        VStack(alignment: .leading, spacing: 10) {
          header(count: groups, visible: columns, tracks: tracks)
          ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
              ForEach(0..<groups, id: \.self) { group in
                VStack(spacing: 2) {
                  ForEach((group * rows)..<min(tracks.count, (group + 1) * rows), id: \.self) {
                    offset in
                    TrackRow(track: tracks[offset], compact: true) {
                      player.activate(tracks, at: offset)
                    }
                  }
                }
                .frame(width: slot)
                .id(group)
              }
            }
            .scrollTargetLayout()
          }
          .frame(height: CGFloat(rows * 62))
          .scrollIndicators(.never, axes: .horizontal)
          .scrollTargetBehavior(.viewAligned)
          .scrollPosition(id: $position, anchor: .leading)
        }
      }
    case .collections(let items):
      let gap = palette.theme.spacing
      let target: CGFloat = 210
      let count = visibleColumns
      let size = full ? max(1, (width - CGFloat(count - 1) * gap) / CGFloat(count)) : target - gap
      if full {
        LazyVGrid(
          columns: Array(
            repeating: GridItem(.flexible(), spacing: gap, alignment: .top), count: count),
          alignment: .leading, spacing: 20
        ) {
          ForEach(items.indices, id: \.self) { i in
            if items[i].browse != featured { CollectionTile(link: items[i], size: size) }
          }
        }
      } else {
        VStack(alignment: .leading, spacing: 14) {
          header(count: items.count, visible: count)
          ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: gap) {
              ForEach(items.indices, id: \.self) { i in
                CollectionTile(link: items[i], size: size).id(i)
              }
            }
            .scrollTargetLayout()
          }
          .scrollIndicators(.never, axes: .horizontal)
          .scrollTargetBehavior(.viewAligned)
          .scrollPosition(id: $position, anchor: .leading)
        }
      }
    }
  }

  private func header(count: Int, visible: Int, tracks: [Track] = []) -> some View {
    let index = position ?? 0
    return HStack(spacing: 10) {
      Text(verbatim: shelf.title).font(palette.theme.title).lineLimit(1)
      if !tracks.isEmpty {
        Button("Play", systemImage: "play.circle.fill") {
          if case .music(.collection(let artist)) = workspace.route, artist.isArtist,
            shelf.songList
          {
            workspace.artists.play(.fifty, by: artist, in: workspace)
          } else {
            player.play(tracks)
          }
        }
        .buttonStyle(.plain).font(.title2).foregroundStyle(palette.accent)
        .labelStyle(.iconOnly)
      }
      Spacer()
      if let target = shelf.destination {
        Button {
          workspace.show(target)
        } label: {
          HStack(spacing: 4) {
            Text("See All")
            Image(systemName: "chevron.right").imageScale(.small)
          }
          .foregroundStyle(palette.accent)
        }.buttonStyle(.plain)
      }
      if count > visible {
        HStack(spacing: 5) {
          Button("Previous Page", systemImage: "chevron.left") {
            withAnimation { position = max(0, index - visible) }
          }.disabled(index <= 0)
          Button("Next Page", systemImage: "chevron.right") {
            withAnimation { position = min(count - visible, index + visible) }
          }.disabled(index >= count - visible)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .font(.body.weight(.semibold))
      }
    }
  }
}
