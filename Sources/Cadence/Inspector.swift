import Playback
import SwiftUI

struct Inspector: View {
  @Environment(Workspace.self) private var workspace
  @Environment(Player.self) private var player
  var stage: Panel?
  private var showingLyrics: Bool { (stage ?? workspace.panel) == .lyrics }

  @State private var lyrics: String?
  @State private var failed: String?
  @State private var loading = false
  @State private var clearing = false
  @State private var lyricRequest = UUID()

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        if let stage {
          NavigationTabs(
            title: "Now Playing",
            selection: Binding(get: { stage }, set: { workspace.nowPlaying = $0 }),
            options: [.queue, .lyrics]
          ) { item in
            Label(
              item == .queue ? "Queue" : "Lyrics",
              systemImage: item == .queue ? "list.bullet" : "quote.bubble")
          }
        } else {
          Text(showingLyrics ? "Lyrics" : "Queue").font(.title2.bold())
        }
        Spacer()
        if !showingLyrics, player.current != nil {
          Text(verbatim: String(player.queue.count))
            .monospacedDigit().foregroundStyle(.secondary)
          Button("Clear Queue", systemImage: "trash") { clearing = true }
            .iconButton().help("Clear Queue")
            .confirmationDialog("Stop playback and clear the queue?", isPresented: $clearing) {
              Button("Clear Queue", role: .destructive) { player.clearQueue() }
            }
        }
        if stage == nil {
          Button("Close", systemImage: "xmark") { workspace.panel = nil }
            .iconButton().help("Close")
        }
      }.padding(.horizontal, stage == nil ? 16 : 20).padding(.vertical, stage == nil ? 16 : 17)
      Divider().padding(.horizontal, stage == nil ? 0 : 18)
      if let track = player.current {
        if showingLyrics {
          ScrollView {
            VStack(alignment: .leading, spacing: 16) {
              if stage == nil { Text(verbatim: track.title).font(.headline) }
              if loading {
                ProgressView().controlSize(.small)
              } else if let failed {
                Text(verbatim: failed).foregroundStyle(.secondary)
                Button("Retry") { lyricRequest = UUID() }.actionButton()
              } else if let lyrics {
                Text(verbatim: lyrics).textSelection(.enabled)
                  .font(
                    stage == nil ? .title3.weight(.medium) : .system(size: 23, weight: .semibold)
                  )
                  .lineSpacing(stage == nil ? 8 : 12)
              } else {
                Text("No lyrics available").foregroundStyle(.secondary)
              }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(stage == nil ? 16 : 26)
          }
          .task(id: lyricRequest) {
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
          .id(track.id)
        } else {
          ScrollViewReader { reader in
            ScrollView {
              LazyVStack(spacing: 1) {
                ForEach(player.playOrder, id: \.self) { offset in
                  if player.queue.indices.contains(offset) {
                    TrackRow(
                      track: player.queue[offset], compact: true, queueIndex: offset,
                      showDuration: stage != nil
                    ) {
                      if player.index == offset { player.toggle() } else { player.select(offset) }
                    }.id(offset)
                  }
                }
              }.padding(stage == nil ? 8 : 13)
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
