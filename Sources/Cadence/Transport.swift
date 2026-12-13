import Playback
import SwiftUI

struct PlaybackStatus: View {
  @Environment(Player.self) private var player

  var body: some View {
    HStack(spacing: 6) {
      if player.phase == .buffering, let fraction = player.bufferFraction {
        ProgressView(value: fraction).progressViewStyle(.circular).controlSize(.mini)
        Text("Buffering…")
        Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
      } else {
        ProgressView().controlSize(.mini)
        switch player.phase {
        case .signingIn: Text("Checking sign-in…")
        case .resolving: Text("Finding audio…")
        default: Text("Starting playback…")
        }
      }
    }.foregroundStyle(.secondary)
  }
}

struct PlaybackButtons: View {
  @Environment(\.palette) private var palette
  @Environment(Player.self) private var player
  var large = false

  private var repeatHelp: LocalizedStringKey {
    switch player.loop {
    case .off: "Repeat All"
    case .queue: "Repeat One"
    case .track: "Turn Off Repeat"
    }
  }

  var body: some View {
    let spotify = palette.theme == .spotify
    let material = palette.theme == .material
    let size: CGFloat = large ? 50 : 38
    HStack(spacing: large ? 20 : material ? 12 : 10) {
      Button("Shuffle", systemImage: "shuffle") { player.shuffle.toggle() }
        .foregroundStyle(player.shuffle ? palette.accent : .secondary)
        .help(player.shuffle ? "Turn Off Shuffle" : "Shuffle")
      Button("Previous", systemImage: spotify ? "backward.end.fill" : "backward.fill") {
        player.previous()
      }
      .font(.system(size: large ? 23 : 18))
      .help("Previous")
      Button {
        player.toggle()
      } label: {
        ZStack {
          RoundedRectangle(cornerRadius: material ? 14 : size / 2, style: .continuous)
            .fill(spotify ? palette.selected : palette.accent)
          Image(systemName: player.active ? "pause.fill" : "play.fill")
            .foregroundStyle(spotify ? palette.onSelected : palette.onAccent)
            .font(.system(size: large ? 21 : 17, weight: .bold))
            .offset(x: player.active ? 0 : 1)
        }.frame(width: material ? size + 12 : size, height: size)
      }.accessibilityLabel(player.active ? "Pause" : "Play")
        .help(player.active ? "Pause" : "Play")
        .buttonStyle(.plain)
      Button("Next", systemImage: spotify ? "forward.end.fill" : "forward.fill") { player.next() }
        .font(.system(size: large ? 23 : 18))
        .help("Next")
        .disabled(!player.canAdvance)
      Button("Repeat", systemImage: player.loop == .track ? "repeat.1" : "repeat") {
        switch player.loop {
        case .off: player.loop = .queue
        case .queue: player.loop = .track
        case .track: player.loop = .off
        }
      }
      .foregroundStyle(player.loop == .off ? Color.secondary : palette.accent)
      .help(repeatHelp)
    }.font(.system(size: large ? 17 : 15, weight: .medium))
      .buttonStyle(TransportStyle())
      .labelStyle(.iconOnly)
      .padding(.horizontal, large ? 16 : 10).padding(.vertical, 3)
      .controlSurface(.transport)
  }
}

struct VolumeControl: View {
  @Environment(Player.self) private var player

  var body: some View {
    @Bindable var player = player
    HStack(spacing: 5) {
      Button(
        player.volume == 0 ? "Unmute" : "Mute",
        systemImage: player.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill"
      ) {
        player.toggleMute()
      }
      .help(player.volume == 0 ? "Unmute" : "Mute")
      PlaybackSlider(value: $player.volume).frame(width: 85)
        .accessibilityLabel("Volume")
    }
    .labelStyle(.iconOnly)
    .buttonStyle(TransportStyle())
  }
}

struct TransportStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    Face(configuration: configuration)
  }

  private struct Face: View {
    let configuration: ButtonStyle.Configuration
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
      configuration.label
        .frame(width: 32, height: 32)
        .contentShape(Circle())
        .background(
          Color.primary.opacity(configuration.isPressed ? 0.14 : hovering && enabled ? 0.07 : 0),
          in: Circle()
        )
        .opacity(enabled ? 1 : 0.4)
        .onHover { hovering = $0 }
    }
  }
}

struct ProgressControl: View {
  @Environment(Player.self) private var player
  @State private var draft: Double?
  @State private var editingIndex: Int?

  var body: some View {
    let timeline = player.timeline
    let maxTime = max(1, timeline.duration)
    HStack(spacing: 8) {
      Text(timeString(Int(draft ?? timeline.elapsed)))
        .frame(width: maxTime >= 3600 ? 52 : 36, alignment: .trailing)
      PlaybackSlider(
        value: Binding(get: { min(maxTime, draft ?? timeline.elapsed) }, set: { draft = $0 }),
        limit: maxTime,
        onEditingChanged: { editing in
          if editing {
            editingIndex = player.index
          } else {
            if editingIndex == player.index, let draft { player.seek(to: draft) }
            draft = nil
            editingIndex = nil
          }
        }
      )
      .disabled(!player.canSeek)
      .accessibilityLabel("Position")
      Text(timeString(Int(timeline.duration)))
        .frame(width: maxTime >= 3600 ? 52 : 36, alignment: .leading)
    }
    .onChange(of: player.current?.id) { _, _ in
      draft = nil
      editingIndex = nil
    }
    .font(.caption.monospacedDigit())
    .foregroundStyle(.secondary)
  }
}
