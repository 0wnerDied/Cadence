import Music
import Playback
import SwiftUI

struct PlayerCover: View {
  @Environment(Player.self) private var player
  @Environment(Workspace.self) private var workspace
  @Environment(\.palette) private var palette
  @State private var hovering = false

  var body: some View {
    Button {
      workspace.expandPlayer()
    } label: {
      Artwork(url: player.current?.artwork, size: 56, showNote: !hovering)
        .overlay {
          if hovering {
            RoundedRectangle(cornerRadius: min(10, palette.theme.radius)).fill(.black.opacity(0.42))
            Image(systemName: "arrow.up.left.and.arrow.down.right")
              .font(.body.bold()).foregroundStyle(.white)
          }
        }
    }
    .buttonStyle(.plain)
    .onHover { hovering = $0 }
    .accessibilityLabel("Show Now Playing")
    .help("Show Now Playing")
  }
}

struct PlaybackNotice: View {
  @Environment(Workspace.self) private var workspace
  let notice: MusicOutput.Notice

  var body: some View {
    Button {
      workspace.playback.showingSite = true
    } label: {
      HStack(spacing: 4) {
        Text(notice == .sponsored ? "Sponsored" : "Continue on YouTube Music")
        Image(systemName: "arrow.up.right").imageScale(.small)
      }
    }
    .buttonStyle(.plain).font(.callout).foregroundStyle(.secondary).help("Open Website")
  }
}

struct MusicStage: View {
  @Environment(Workspace.self) private var workspace
  @Environment(Player.self) private var player
  @Environment(\.palette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let track: Track
  let panel: Panel

  var body: some View {
    VStack(spacing: 0) {
      toolbar
      GeometryReader { geo in
        let height = geo.size.height
        let width = min(geo.size.width, 1370)
        let panelWidth = min(550, width * 0.43)
        let size = min(530, width * 0.415, max(220, height - 205))
        HStack(spacing: 0) {
          VStack(spacing: 0) {
            Artwork(url: track.artwork, size: size)
              .id(track.artwork)
              .shadow(color: .black.opacity(palette.mode == .dark ? 0.32 : 0.16), radius: 18, y: 10)
              .contextMenu { TrackMenu(track: track) }
              .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: track.artwork)
            details.padding(.top, 20)
            ProgressControl().padding(.top, 12)
            PlaybackButtons(large: true).padding(.top, 11)
          }
          .frame(width: max(320, size))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          Inspector(panel: panel, expanded: true)
            .frame(width: panelWidth)
            .background(
              palette.surface.opacity(palette.mode == .dark ? 0.45 : 0.62),
              in: RoundedRectangle(cornerRadius: palette.theme.radius + 10, style: .continuous)
            )
            .overlay {
              RoundedRectangle(cornerRadius: palette.theme.radius + 10, style: .continuous)
                .strokeBorder(.primary.opacity(0.055))
                .allowsHitTesting(false)
            }
            .padding(.vertical, 18)
            .padding(.trailing, width * 0.045)
        }
        .frame(width: width, height: height)
        .frame(maxWidth: .infinity)
      }
      .padding(.bottom, 18)
    }
    .background { CoverBackdrop(url: track.artwork) }
  }

  private var toolbar: some View {
    HStack(spacing: 8) {
      Button("Collapse Player", systemImage: "chevron.down") { workspace.collapsePlayer() }
        .keyboardShortcut(.cancelAction)
        .iconButton()
        .font(.system(size: 16, weight: .semibold)).help("Collapse Player")
      Spacer()
      VolumeControl().font(.system(size: 15, weight: .medium))
        .padding(.leading, 4).padding(.trailing, 14).padding(.vertical, 2).controlGlass()
    }
    .padding(.leading, 88).padding(.trailing, 28)
    .frame(height: 54)
    .overlay {
      Label("Now Playing", systemImage: "waveform")
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(.secondary)
    }
  }

  private var details: some View {
    HStack(spacing: 14) {
      VStack(alignment: .leading, spacing: 4) {
        Text(verbatim: track.title).font(.system(size: 24, weight: .bold))
        if let notice = workspace.playback.notice {
          PlaybackNotice(notice: notice)
        } else if case .failed(let message) = player.phase {
          Button("Retry") { player.toggle() }.help(message).actionButton()
        } else if player.phase.waiting || player.phase == .signingIn {
          HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text(player.phase == .buffering ? "Buffering…" : "Connecting…")
          }.foregroundStyle(.secondary)
        } else {
          Text(
            verbatim: [track.artist, track.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(
              separator: "  ·  ")
          )
          .font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary)
        }
      }
      .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
      .help("\(track.title)\n\(track.artist)")
      HStack(spacing: 8) {
        Heart(track: track).font(.system(size: 16, weight: .medium))
        Menu {
          TrackMenu(track: track)
        } label: {
          Image(systemName: "ellipsis").frame(width: 24, height: 32).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .font(.system(size: 17, weight: .bold)).foregroundStyle(.primary)
        .accessibilityLabel("More")
      }
      .padding(.horizontal, 10).padding(.vertical, 2).controlGlass()
    }
    .frame(height: 56)
    .contextMenu { TrackMenu(track: track) }
  }
}
