import Playback
import SwiftUI

struct Inspector: View {
  @Environment(Workspace.self) private var workspace
  @Environment(Player.self) private var player
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let panel: Panel
  var expanded = false

  @State private var clearing = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        if expanded {
          NavigationTabs(
            title: "Now Playing",
            selection: Binding(get: { panel }, set: { workspace.nowPlaying = $0 }),
            options: [.queue, .lyrics]
          ) { item in
            Label(
              item == .queue ? "Queue" : "Lyrics",
              systemImage: item == .queue ? "list.bullet" : "quote.bubble")
          }
        } else {
          Text(panel == .lyrics ? "Lyrics" : "Queue").font(.title2.bold()).id(panel)
        }
        Spacer()
        if panel == .queue, player.current != nil {
          Text(verbatim: String(player.queue.count))
            .monospacedDigit().foregroundStyle(.secondary)
          Button("Clear Queue", systemImage: "trash") { clearing = true }
            .iconButton().help("Clear Queue")
            .confirmationDialog("Stop playback and clear the queue?", isPresented: $clearing) {
              Button("Clear Queue", role: .destructive) { player.clearQueue() }
            }
        }
        if !expanded {
          Button("Close", systemImage: "xmark") { workspace.panel = nil }
            .iconButton().help("Close")
        }
      }.padding(.horizontal, expanded ? 20 : 16).padding(.vertical, expanded ? 17 : 16)
      Divider().padding(.horizontal, expanded ? 18 : 0)
      ZStack {
        if let track = player.current {
          if panel == .lyrics {
            if expanded || workspace.nowPlaying == nil {
              LyricsPane(track: track, expanded: expanded).id(track.id)
            }
          } else {
            ScrollViewReader { reader in
              ScrollView {
                LazyVStack(spacing: 1) {
                  ForEach(player.playOrder, id: \.self) { offset in
                    if player.queue.indices.contains(offset) {
                      TrackRow(
                        track: player.queue[offset], compact: true, queueIndex: offset,
                        showDuration: expanded
                      ) {
                        if player.index == offset { player.toggle() } else { player.select(offset) }
                      }.id(offset)
                    }
                  }
                }.padding(expanded ? 13 : 8)
              }.onChange(of: player.index, initial: true) { _, index in
                reader.scrollTo(index, anchor: .center)
              }
              .onChange(of: player.shuffle) { reader.scrollTo(player.index, anchor: .center) }
            }
          }
        } else {
          ContentUnavailableView("Not Playing", systemImage: "music.note")
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: panel)
  }
}
