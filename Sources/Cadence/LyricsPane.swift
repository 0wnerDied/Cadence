import Music
import Playback
import SwiftUI

@MainActor @Observable final class LyricsStore {
  struct Request: Equatable {
    let track: Track
    let match: Bool
    let duration: Double
    let revision: UUID
  }

  enum Source: String {
    case youtube = "YouTube Music"
    case lrclib = "LRCLIB"
    case file = "Lyricify / LRC"
  }

  private enum Lookup: Sendable {
    case requestYouTube
    case found(Lyrics, Source)
    case unavailable(Error?)
  }

  enum State {
    case loading
    case loaded(Lyrics, Source)
    case empty
    case failed(String)

    var loading: Bool {
      if case .loading = self { return true }
      return false
    }
  }

  private(set) var state = State.loading
  private(set) var request: Request?
  var offset = 0
  private(set) var revision = UUID()

  var source: Source? {
    if case .loaded(_, let source) = state { return source }
    return nil
  }

  func retry() {
    request = nil
    revision = UUID()
  }

  func load(_ key: Request, client: MusicClient) async {
    guard !Task.isCancelled, revision == key.revision else { return }
    if request == key, source != nil { return }
    if request?.track.id != key.track.id { offset = 0 }
    if request?.track.id == key.track.id, source == .file { return }
    request = key
    state = .loading
    await withTaskGroup(of: Lookup.self) { group in
      defer { group.cancelAll() }
      let match = key.match && key.duration.isFinite && key.duration > 0
      if match {
        group.addTask {
          guard let timed = try? await client.matchedLyrics(for: key.track, duration: key.duration)
          else { return .requestYouTube }
          return .found(.synced(timed), .lrclib)
        }
      }

      // A fast match saves both YouTube requests. A miss starts them immediately.
      group.addTask {
        if match { try? await Task.sleep(for: .milliseconds(200)) }
        return .requestYouTube
      }

      var requested = false
      var unavailable = State.empty
      for await result in group {
        guard !Task.isCancelled, request == key, revision == key.revision else { return }
        switch result {
        case .requestYouTube:
          guard !requested else { continue }
          requested = true
          group.addTask {
            do {
              let lyrics = try await client.lyrics(for: key.track)
              return lyrics.map { .found($0, .youtube) } ?? .unavailable(nil)
            } catch {
              return .unavailable(error)
            }
          }
        case .found(let lyrics, let source):
          state = .loaded(lyrics, source)
          if case .synced = lyrics { return }
        case .unavailable(let error):
          if let error { unavailable = .failed(error.localizedDescription) }
        }
      }
      guard !Task.isCancelled, request == key, revision == key.revision, source == nil else {
        return
      }
      state = unavailable
    }
  }

  func useFile(_ lyrics: TimedLyrics, for track: Track) {
    guard request?.track.id == track.id else { return }
    state = .loaded(.synced(lyrics), .file)
    offset = 0
    revision = UUID()
  }
}

struct LyricsPane: View {
  @Environment(Workspace.self) private var workspace
  @Environment(Player.self) private var player
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage("matchTimedLyrics") private var match = true
  @State private var choosing = false
  @State private var invalidFile = false
  let track: Track
  let expanded: Bool

  private var store: LyricsStore { workspace.lyrics }

  private var state: LyricsStore.State {
    store.request?.track.id == track.id ? store.state : .loading
  }

  var body: some View {
    let duration =
      track.duration.flatMap { $0 > 0 ? Double($0) : nil } ?? player.timeline.duration.rounded()
    let request =
      player.phase == .selecting
      ? nil
      : LyricsStore.Request(
        track: track, match: match, duration: duration, revision: store.revision)
    VStack(spacing: 0) {
      HStack {
        if !expanded { Text(verbatim: track.title).font(.headline).lineLimit(1) }
        Spacer(minLength: 4)
        options
      }.padding(.horizontal, 16).padding(.top, 10)

      ZStack {
        switch state {
        case .loading:
          ProgressView().controlSize(.small)
        case .failed(let message):
          VStack(spacing: 12) {
            Text(verbatim: message).foregroundStyle(.secondary)
            Button("Retry") { store.retry() }.actionButton()
          }.padding()
        case .empty:
          VStack(spacing: 12) {
            Text("No lyrics available").foregroundStyle(.secondary)
            Button("Open Lyrics File…") { choosing = true }.actionButton()
          }
        case .loaded(.plain(let text), _):
          ScrollView {
            Text(verbatim: text).textSelection(.enabled)
              .font(expanded ? .system(size: 23, weight: .semibold) : .title3.weight(.medium))
              .lineSpacing(expanded ? 12 : 8)
              .frame(maxWidth: .infinity, alignment: .leading).padding(expanded ? 26 : 16)
          }
        case .loaded(.synced(let lyrics), _):
          RollingLyrics(lyrics: lyrics, expanded: expanded, offset: Double(store.offset) / 1000)
            .id(store.revision)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .clipped()
    }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: state.loading)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: store.revision)
    .task(id: request) {
      if let request { await store.load(request, client: player.client) }
    }
    .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
      guard case .success(let url) = result else { return }
      Task {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
          let lyrics = try await TimedLyrics.readFile(at: url)
          store.useFile(lyrics, for: track)
        } catch { invalidFile = true }
      }
    }
    .alert("Cannot read lyrics", isPresented: $invalidFile) {
    } message: {
      Text("Choose a UTF-8 Lyricify Lines, Lyricify Syllable or LRC file up to 1 MB.")
    }
  }

  private var options: some View {
    Menu {
      Toggle("Match timed lyrics with LRCLIB", isOn: $match)
      Button("Open Lyrics File…") { choosing = true }
      Button("Reload Online Lyrics") { store.retry() }
      if case .loaded(.synced, _) = state {
        Divider()
        Button("Lyrics Earlier (0.25 s)") { store.offset += 250 }.disabled(store.offset >= 10000)
        Button("Lyrics Later (0.25 s)") { store.offset -= 250 }.disabled(store.offset <= -10000)
        Button("Reset Timing") { store.offset = 0 }.disabled(store.offset == 0)
      }
    } label: {
      HStack(spacing: 6) {
        Image(systemName: "slider.horizontal.3")
        if case .loaded(_, let source) = state { Text(verbatim: source.rawValue) }
        if store.offset != 0 {
          Text(verbatim: String(format: "%+.2f s", Double(store.offset) / 1000))
        }
      }.font(.caption.weight(.medium)).lineLimit(1)

    }
    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    .padding(.horizontal, 9).frame(height: 28).controlSurface().help("Lyrics Settings")
    .accessibilityLabel("Lyrics Settings")
  }
}
