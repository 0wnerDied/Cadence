import Music
import Playback
import SwiftUI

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
        Artwork(url: link.artwork, size: size, round: link.isArtist)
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
  }
}

struct ShelfView: View {
  @Environment(\.palette) private var palette
  @Environment(Player.self) private var player
  let shelf: Shelf
  let width: CGFloat
  var full = false
  @State private var position: Int?

  var body: some View {
    switch shelf.content {
    case .tracks(let tracks):
      if full {
        TrackList(tracks: tracks)
      } else {
        let columns = max(1, Int(width / 253))
        let rows = min(3, max(1, (tracks.count + columns - 1) / columns))
        let groups = (tracks.count + rows - 1) / rows
        let slot = max(1, (width - 14 * CGFloat(columns - 1)) / CGFloat(columns))
        VStack(alignment: .leading, spacing: 10) {
          header(count: groups, visible: columns, tracks: tracks)
          ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
              ForEach(0..<groups, id: \.self) { group in
                VStack(spacing: 2) {
                  ForEach((group * rows)..<min(tracks.count, (group + 1) * rows), id: \.self) {
                    offset in
                    TrackRow(track: tracks[offset], compact: true) {
                      if player.current?.id == tracks[offset].id {
                        player.toggle()
                      } else {
                        player.play(tracks, at: offset)
                      }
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
      let target: CGFloat = palette.theme == .material ? 218 : 194
      let count = max(2, Int((width + gap) / target))
      let size = max(1, (width - CGFloat(count - 1) * gap) / CGFloat(count))
      if full {
        LazyVGrid(
          columns: Array(
            repeating: GridItem(.flexible(), spacing: gap, alignment: .top), count: count),
          alignment: .leading, spacing: 20
        ) {
          ForEach(items.indices, id: \.self) { i in CollectionTile(link: items[i], size: size) }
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
        Button("Play", systemImage: "play.circle.fill") { player.play(tracks) }
          .buttonStyle(.plain).font(.title2).foregroundStyle(palette.accent)
          .labelStyle(.iconOnly)
      }
      Spacer()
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
