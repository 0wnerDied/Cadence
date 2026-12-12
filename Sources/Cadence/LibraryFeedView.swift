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
  @Environment(\.palette) private var palette
  @State private var shelves: [Shelf] = []
  @State private var tracks: [Track] = []
  @State private var collections: [CollectionLink] = []
  @State private var phase: Phase = .loading(0)
  @State private var editable = false

  private var editablePlaylist: CollectionLink? {
    guard editable, case .playlist(let link) = source else { return nil }
    return link
  }

  var body: some View {
    Group {
      if !tracks.isEmpty, source == .history || source == .likes {
        VStack(alignment: .leading, spacing: 12) {
          HStack {
            PlayActions(tracks: tracks)
            Spacer()
            switch phase {
            case .loading: ProgressView().controlSize(.small)
            case .failed(let message):
              Text(verbatim: message).foregroundStyle(.secondary).lineLimit(1).help(message)
              Button("Retry") { workspace.refresh() }.actionButton()
            case .ready: EmptyView()
            }
          }
          TrackTable(tracks: tracks, loadMore: loadMore)
        }
      } else {
        feed
      }
    }
    .task(id: phase) {
      guard case .loading(let start) = phase, let profile = workspace.account.profile else {
        return
      }
      if start == 0, let cached = profile.preview(for: source) {
        display(cached, replacing: true)
      }
      do {
        let batch = try await reader.read(source, from: start, store: workspace.account.store)
        try Task.checkCancellation()
        if start == 0 { profile.remember(batch.items, for: source) }
        editable = batch.editable
        display(batch.items, replacing: start == 0)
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

  private var loadMore: (() -> Void)? {
    guard case .ready(let next?) = phase else { return nil }
    return {
      guard phase == .ready(next: next) else { return }
      phase = .loading(next)
    }
  }

  private var feed: some View {
    GeometryReader { proxy in
      let width = max(1, proxy.size.width - 56)
      let inset = source.isPlaylist || source == .recommendations
      ScrollView {
        LazyVStack(alignment: .leading, spacing: palette.theme == .spotify ? 21 : 26) {
          ForEach(shelves.indices, id: \.self) { index in
            ShelfView(shelf: shelves[index], width: width).equatable().frame(width: width)
          }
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
            } else if tracks.isEmpty && collections.isEmpty && shelves.isEmpty {
              ContentUnavailableView("Nothing saved here yet", systemImage: "music.note.list")
                .frame(height: 240)
            }
          case .failed(let message):
            VStack(spacing: 12) {
              Text(verbatim: message).foregroundStyle(.secondary)
              Button("Retry") { workspace.refresh() }.actionButton()
            }
            .frame(maxWidth: .infinity).padding(.vertical, 32)
          }
        }
        .padding(.horizontal, inset ? 28 : 0).padding(.top, inset ? 24 : 0)
        .padding(.bottom, 32)
      }
    }
  }

  private func display(_ items: LibraryReader.Batch.Items, replacing: Bool) {
    switch items {
    case .shelves(let incoming):
      if replacing { shelves = incoming } else { shelves.append(contentsOf: incoming) }
    case .tracks(let songs):
      if replacing { tracks = songs } else { tracks.append(contentsOf: songs) }
    case .collections(let links):
      if replacing { collections = [] }
      var seen = Set(collections.map(\.browse))
      collections.append(contentsOf: links.filter { seen.insert($0.browse).inserted })
    }
  }
}
