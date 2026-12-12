import Music
import SwiftUI

struct AccountPlaylist: View {
  private enum Phase: Equatable {
    case loading(Int)
    case ready(next: Int?)
    case failed(String)
  }

  let link: CollectionLink
  @Environment(Workspace.self) private var workspace
  @State private var reader = PlaylistReader()
  @State private var tracks: [Track] = []
  @State private var phase: Phase = .loading(0)

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 26) {
        CollectionHeader(link: link) {
          if !tracks.isEmpty { PlayActions(tracks: tracks) }
        }
        if !tracks.isEmpty { TrackList(tracks: tracks) }
        switch phase {
        case .loading:
          ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 32)
        case .ready(let next):
          if let next {
            Color.clear.frame(height: 1).id(next).onAppear { phase = .loading(next) }
          } else if tracks.isEmpty {
            ContentUnavailableView("No songs found", systemImage: "music.note.list")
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
      .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 32)
    }
    .task(id: phase) {
      guard case .loading(let start) = phase else { return }
      do {
        let batch = try await reader.read(link, from: start, store: workspace.account.store)
        try Task.checkCancellation()
        tracks.append(contentsOf: batch.tracks)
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
