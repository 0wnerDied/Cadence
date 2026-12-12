import Music
import Playback
import SwiftUI

struct PlayerBar: View {
  @Environment(\.palette) private var palette
  @Environment(Workspace.self) private var workspace
  @Environment(Player.self) private var player
  @State private var priorVolume: Double = 1

  var body: some View {
    @Bindable var player = player
    VStack(spacing: 0) {
      if case .failed(let message) = player.phase {
        HStack(spacing: 8) {
          Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
          Text(verbatim: message).lineLimit(2).textSelection(.enabled)
          Spacer()
          Button("Retry") { player.toggle() }
          if let url = player.current?.shareURL {
            Button("Open in YouTube Music") { workspace.openMusic(url) }
              .buttonStyle(.borderedProminent)
          }
        }.padding(.horizontal, 24).padding(.top, 10)
      }
      HStack(spacing: 18) {
        HStack(spacing: 12) {
          Artwork(url: player.current?.artwork, size: 56)
          if let current = player.current {
            VStack(alignment: .leading, spacing: 5) {
              Text(verbatim: current.title).font(.system(size: 14, weight: .semibold))
              if player.phase.waiting {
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
            .contextMenu { TrackMenu(track: current) }
            Heart(track: current)
          } else {
            Text("Not Playing").foregroundStyle(.secondary)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        VStack(spacing: 4) {
          HStack(spacing: 22) {
            Button("Shuffle", systemImage: "shuffle") { player.shuffle.toggle() }
              .foregroundStyle(player.shuffle ? palette.accent : .secondary)
            Button("Previous", systemImage: "backward.fill") { player.previous() }
              .font(.system(size: 18))
            Button {
              player.toggle()
            } label: {
              ZStack {
                RoundedRectangle(
                  cornerRadius: palette.theme == .material ? 13 : 20, style: .continuous
                ).fill(palette.theme == .spotify ? Color.primary : palette.accent)
                Image(systemName: player.active ? "pause.fill" : "play.fill")
                  .foregroundStyle(palette.theme == .spotify ? palette.base : palette.onAccent)
                  .font(.system(size: 17, weight: .bold))
                  .offset(x: player.active ? 0 : 1)
              }.frame(width: 38, height: 38)
            }.accessibilityLabel(player.active ? "Pause" : "Play")
              .help(player.active ? "Pause" : "Play")
            Button("Next", systemImage: "forward.fill") { player.next() }
              .font(.system(size: 18))
              .disabled(!player.canAdvance)
            Button("Repeat", systemImage: player.loop == .track ? "repeat.1" : "repeat") {
              switch player.loop {
              case .off: player.loop = .queue
              case .queue: player.loop = .track
              case .track: player.loop = .off
              }
            }
            .foregroundStyle(player.loop == .off ? Color.secondary : palette.accent)
          }.font(.system(size: 15, weight: .medium))
          ProgressControl()
        }
        .frame(minWidth: 300, idealWidth: 430, maxWidth: 550)
        .disabled(player.current == nil)
        HStack(spacing: 14) {
          Button("Lyrics", systemImage: "quote.bubble") { workspace.toggle(.lyrics) }
            .foregroundStyle(workspace.panel == .lyrics ? palette.accent : .primary)
          Button("Queue", systemImage: "list.bullet") { workspace.toggle(.queue) }
            .foregroundStyle(workspace.panel == .queue ? palette.accent : .primary)
          Divider().frame(height: 20)
          HStack(spacing: 5) {
            Button(
              "Mute", systemImage: player.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill"
            ) {
              if player.volume == 0 {
                player.volume = priorVolume
              } else {
                priorVolume = player.volume
                player.volume = 0
              }
            }
            Slider(value: $player.volume, in: 0...1).controlSize(.small).frame(width: 85)
              .accessibilityLabel("Volume")
          }
        }
        .font(.system(size: 15, weight: .medium))
        .frame(minWidth: 210, maxWidth: .infinity, alignment: .trailing)
      }
      .padding(.horizontal, 24)
      .frame(height: palette.theme == .material ? 92 : 84)
      .buttonStyle(.plain).labelStyle(.iconOnly)
    }
    .background(palette.base)
  }
}

private struct ProgressControl: View {
  @Environment(Player.self) private var player
  @State private var draft: Double?
  @State private var editingIndex: Int?

  var body: some View {
    let timeline = player.timeline
    let maxTime = max(1, timeline.duration)
    HStack(spacing: 8) {
      Text(timeString(Int(draft ?? timeline.elapsed)))
      Slider(
        value: Binding(get: { min(maxTime, draft ?? timeline.elapsed) }, set: { draft = $0 }),
        in: 0...maxTime,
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
      .controlSize(.small)
      .accessibilityLabel("Position")
      Text(timeString(Int(timeline.duration)))
    }
    .onChange(of: player.current?.id) { _, _ in
      draft = nil
      editingIndex = nil
    }
    .font(.caption.monospacedDigit())
    .foregroundStyle(.secondary)
  }
}

struct Inspector: View {
  @Environment(Workspace.self) private var workspace
  @Environment(Player.self) private var player
  @State private var lyrics: String?
  @State private var failed: String?
  @State private var loading = false
  @State private var clearing = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text(workspace.panel == .lyrics ? "Lyrics" : "Queue").font(.title2.bold())
        Spacer()
        if workspace.panel == .queue, player.current != nil {
          Text(verbatim: String(player.queue.count))
            .monospacedDigit().foregroundStyle(.secondary)
          Button("Clear Queue", systemImage: "trash") { clearing = true }
            .buttonStyle(.plain).labelStyle(.iconOnly).help("Clear Queue")
            .confirmationDialog("Stop playback and clear the queue?", isPresented: $clearing) {
              Button("Clear Queue", role: .destructive) { player.clearQueue() }
            }
        }
        Button("Close", systemImage: "xmark.circle.fill") { workspace.panel = nil }
          .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.secondary)
      }.padding()
      Divider()
      if let track = player.current {
        if workspace.panel == .lyrics {
          ScrollView {
            VStack(alignment: .leading, spacing: 16) {
              Text(verbatim: track.title).font(.headline)
              if loading {
                ProgressView().controlSize(.small)
              } else if let failed {
                Text(verbatim: failed).foregroundStyle(.secondary)
              } else if let lyrics {
                Text(verbatim: lyrics).textSelection(.enabled).font(.title3.weight(.medium))
                  .lineSpacing(8)
              } else {
                Text("No lyrics available").foregroundStyle(.secondary)
              }
            }.frame(maxWidth: .infinity, alignment: .leading).padding()
          }
          .id(track.id)
          .task(id: track.id) {
            loading = true
            lyrics = nil
            failed = nil
            do {
              let result = try await player.client.lyrics(for: track)
              if !Task.isCancelled { lyrics = result }
            } catch {
              if !Task.isCancelled { failed = error.localizedDescription }
            }
            if !Task.isCancelled { loading = false }
          }
        } else {
          ScrollViewReader { reader in
            ScrollView {
              LazyVStack(spacing: 1) {
                ForEach(player.playOrder, id: \.self) { offset in
                  if player.queue.indices.contains(offset) {
                    TrackRow(track: player.queue[offset], compact: true, queueIndex: offset) {
                      if player.index == offset { player.toggle() } else { player.select(offset) }
                    }.id(offset)
                  }
                }
              }.padding(8)
            }.onChange(of: player.index, initial: true) { _, index in
              reader.scrollTo(index, anchor: .center)
            }
            .onChange(of: player.shuffle) { reader.scrollTo(player.index, anchor: .center) }
          }
        }
      } else {
        ContentUnavailableView("Not Playing", systemImage: "music.note")
      }
      Spacer(minLength: 0)
    }
  }
}
