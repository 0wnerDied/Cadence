import Playback
import SwiftUI

struct PlayerCover: View {
  @Environment(Player.self) private var player
  @Environment(Workspace.self) private var workspace
  @State private var hovering = false
  let expanded: Bool

  private var action: LocalizedStringKey {
    expanded ? "Collapse Player" : "Show YouTube Music Player"
  }

  var body: some View {
    Button {
      workspace.focusSearch = false
      workspace.playback.expanded = !expanded
    } label: {
      Artwork(url: player.current?.artwork, size: expanded ? 38 : 56, showNote: !hovering)
        .overlay {
          if hovering {
            RoundedRectangle(cornerRadius: expanded ? 7 : 10).fill(.black.opacity(0.42))
            Image(systemName: expanded ? "chevron.down" : "arrow.up.left.and.arrow.down.right")
              .font(.body.bold()).foregroundStyle(.white)
          }
        }
    }
    .buttonStyle(.plain)
    .onHover { hovering = $0 }
    .accessibilityLabel(action)
    .help(action)
  }
}

struct MusicStage: View {
  @Environment(Workspace.self) private var workspace
  @Environment(Player.self) private var player
  @Environment(\.palette) private var palette
  let page: MusicPage

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        PlayerCover(expanded: true)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: player.current?.title ?? "YouTube Music")
            .font(.headline).lineLimit(1)
          Text(verbatim: player.current?.artist ?? "")
            .font(.callout).lineLimit(1).foregroundStyle(.secondary)
        }
        Spacer()
        if page.state == .loading { ProgressView().controlSize(.small) }
        if workspace.playback.expanded {
          Button("Collapse Player", systemImage: "chevron.down") {
            workspace.playback.expanded = false
          }.keyboardShortcut(.cancelAction)
        }
      }
      .frame(height: 62)
      .padding(.leading, 94).padding(.trailing, 22)
      MusicSite(view: page.view)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding([.horizontal, .bottom], 12)
    }
    .background(palette.base)
  }
}
