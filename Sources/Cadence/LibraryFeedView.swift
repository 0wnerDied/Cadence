import Music
import SwiftUI

struct LibraryFeedView: View {
  private enum Phase: Equatable {
    case loading(Int)
    case ready(next: Int?)
    case failed(String)
  }

  let source: LibraryFeed
  @Environment(Workspace.self) private var workspace
  @State private var reader = LibraryReader()
  @State private var tracks: [Track] = []
  @State private var collections: [CollectionLink] = []
  @State private var phase: Phase = .loading(0)
  @State private var editable = false

  private var editablePlaylist: CollectionLink? {
    guard editable, case .playlist(let link) = source else { return nil }
    return link
  }

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 26) {
        if case .playlist(let link) = source {
          CollectionHeader(link: link) {
            HStack(spacing: 10) {
              if !tracks.isEmpty { PlayActions(tracks: tracks) }
              if editable { PlaylistEditMenu(link: link) }
            }
          }
        } else if !tracks.isEmpty {
          PlayActions(tracks: tracks)
        }
        if !collections.isEmpty {
          LibraryGrid(links: collections)
        }
        if !tracks.isEmpty {
          TrackList(tracks: tracks).environment(\.editablePlaylist, editablePlaylist)
        }
        switch phase {
        case .loading:
          ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 32)
        case .ready(let next):
          if let next {
            Color.clear.frame(height: 1).id(next).onAppear { phase = .loading(next) }
          } else if tracks.isEmpty && collections.isEmpty {
            ContentUnavailableView("Nothing saved here yet", systemImage: "music.note.list")
              .frame(height: 240)
          }
        case .failed(let message):
          VStack(spacing: 12) {
            Text(verbatim: message).foregroundStyle(.secondary)
            Button("Retry") { workspace.refresh() }
          }
          .frame(maxWidth: .infinity).padding(.vertical, 32)
        }
      }
      .padding(.horizontal, source.isPlaylist ? 28 : 0).padding(.top, source.isPlaylist ? 24 : 0)
      .padding(.bottom, 32)
    }
    .task(id: phase) {
      guard case .loading(let start) = phase else { return }
      do {
        let batch = try await reader.read(source, from: start, store: workspace.account.store)
        try Task.checkCancellation()
        editable = batch.editable
        switch batch.items {
        case .tracks(let songs): tracks.append(contentsOf: songs)
        case .collections(let links):
          var seen = Set(collections.map(\.browse))
          collections.append(contentsOf: links.filter { seen.insert($0.browse).inserted })
        }
        phase = .ready(next: batch.next)
      } catch {
        guard !Task.isCancelled else { return }
        reader.close()
        if case LoginFailure.signedOut = error { workspace.account.sessionExpired() }
        phase = .failed(error.localizedDescription)
      }
    }
    .onDisappear { reader.close() }
  }
}
