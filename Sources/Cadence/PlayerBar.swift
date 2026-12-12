import Music
import Playback
import SwiftUI

struct PlayerBar: View {
  @Environment(\.palette) private var palette
  @Environment(Workspace.self) private var workspace
  @Environment(Player.self) private var player

  var body: some View {
    VStack(spacing: 0) {
      if case .failed(let message) = player.phase {
        HStack(spacing: 8) {
          Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
          Text(verbatim: message).lineLimit(2).textSelection(.enabled)
          Spacer()
          Button("Retry") { player.toggle() }.actionButton()
          if let url = player.current?.shareURL {
            Button("Open in YouTube Music") { workspace.openMusic(url) }
              .actionButton(prominent: true)
          }
        }.padding(.horizontal, 24).padding(.top, 10)
      }
      HStack(spacing: 18) {
        HStack(spacing: 12) {
          if player.current != nil {
            PlayerCover()
          } else {
            Artwork(url: player.current?.artwork, size: 56)
          }
          if let current = player.current {
            VStack(alignment: .leading, spacing: 5) {
              Text(verbatim: current.title).font(.system(size: 14, weight: .semibold))
              if let notice = workspace.playback.notice {
                PlaybackNotice(notice: notice)
              } else if player.phase == .signingIn {
                Text("Checking sign-in…").font(.callout).foregroundStyle(.secondary)
              } else if player.phase.waiting {
                HStack(spacing: 6) {
                  ProgressView().controlSize(.mini)
                  Text(player.phase == .resolving ? "Connecting…" : "Buffering…")
                    .font(.callout).foregroundStyle(.secondary)
                }
              } else {
                Text(verbatim: current.artist).font(.callout).foregroundStyle(.secondary)
              }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help("\(current.title)\n\(current.artist)")
            .contextMenu { TrackMenu(track: current) }
            Heart(track: current)
          } else {
            Text("Not Playing").foregroundStyle(.secondary)
          }
        }
        .frame(minWidth: 226, maxWidth: .infinity, alignment: .leading)
        VStack(spacing: 4) {
          PlaybackButtons()
          ProgressControl()
        }
        .frame(minWidth: 300, idealWidth: 430, maxWidth: 550)
        .disabled(player.current == nil)
        HStack(spacing: 8) {
          Button("Lyrics", systemImage: "quote.bubble") { workspace.toggle(.lyrics) }
            .foregroundStyle(workspace.panel == .lyrics ? palette.accent : .primary)
            .help("Lyrics")
          Button("Queue", systemImage: "list.bullet") { workspace.toggle(.queue) }
            .foregroundStyle(workspace.panel == .queue ? palette.accent : .primary)
            .help("Queue")
          Divider().frame(height: 20)
          VolumeControl()
        }
        .font(.system(size: 15, weight: .medium))
        .buttonStyle(TransportStyle())
        .padding(.leading, 4).padding(.trailing, 12).padding(.vertical, 2)
        .controlGlass()
        .frame(minWidth: 226, maxWidth: .infinity, alignment: .trailing)
      }
      .padding(.horizontal, 24)
      .frame(height: palette.theme == .material ? 92 : 84)
      .buttonStyle(.plain).labelStyle(.iconOnly)
    }
    .background(palette.base)
  }
}
