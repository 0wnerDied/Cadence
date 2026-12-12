import Music
import Playback
import SwiftUI

extension Filter {
  var title: LocalizedStringKey {
    switch self {
    case .songs: "Songs"
    case .albums: "Albums"
    case .artists: "Artists"
    case .playlists: "Playlists"
    case .videos: "Videos"
    case .community: "Community Playlists"
    }
  }
}

struct CatalogView: View {
  @Environment(\.palette) private var palette
  @Environment(Workspace.self) private var workspace
  let request: Request
  @State private var page: Page?
  @State private var error: String?
  @State private var pending = false
  @State private var moreTask: Task<Void, Never>?
  @State private var currentID = UUID()
  @State private var match: CollectionLink?

  var body: some View {
    GeometryReader { geo in
      let width = max(1, geo.size.width - 56)
      ScrollView {
        LazyVStack(alignment: .leading, spacing: palette.theme == .spotify ? 21 : 27) {
          heading
          if let match { SearchArtist(artist: match).id(match.browse) }
          if let page {
            if page.shelves.isEmpty {
              ContentUnavailableView("No results", systemImage: "magnifyingglass")
                .frame(height: 260)
            }
            ForEach(page.shelves.indices, id: \.self) { index in
              ShelfView(
                shelf: page.shelves[index], width: width, full: expanded(index),
                featured: index == 0 ? match?.browse : nil
              )
              .equatable()
              .onAppear {
                if index == page.shelves.count - 1, !expanded(index), error == nil { more() }
              }
            }
          }
          if let error {
            VStack(spacing: 12) {
              Text(verbatim: error).foregroundStyle(.secondary).multilineTextAlignment(.center)
              Button("Retry") {
                if page?.continuation != nil { more() } else { workspace.refresh() }
              }
              if case .collection(let link) = request, let url = link.playlistURL {
                Button("Open in YouTube Music") { workspace.openMusic(url) }
              }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 30)
          } else if pending || page == nil {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 40)
          } else if let cursor = page?.continuation {
            Color.clear.frame(height: 1)
              .id(cursor)
              .onAppear { more() }
          }
        }
        .frame(width: width, alignment: .leading)
        .padding(.horizontal, 28)
        .padding(.top, 24)
        .padding(.bottom, 32)
      }
    }
    .task(id: workspace.reload) {
      moreTask?.cancel()
      currentID = UUID()
      pending = false
      page = nil
      match = nil
      error = nil
      do {
        let result = try await workspace.page(for: request)
        try Task.checkCancellation()
        if case .search(let query, let filter) = request {
          match = result.matchingArtist(query: query, filter: filter)
        }
        page = result
      } catch {
        if !Task.isCancelled { self.error = error.localizedDescription }
      }
    }
    .onDisappear { moreTask?.cancel() }
  }

  private func expanded(_ index: Int) -> Bool {
    switch request {
    case .search, .radio: true
    case .related: false
    case .collection(let link):
      !link.isArtist && index == 0 && (!link.browse.id.hasPrefix("FE") || page?.shelves.count == 1)
    case .browse: false
    }
  }

  @ViewBuilder private var heading: some View {
    switch request {
    case .radio(let track), .related(let track):
      HStack(spacing: 18) {
        Artwork(url: track.artwork, size: 112)
        VStack(alignment: .leading, spacing: 7) {
          Label(
            request == .radio(track) ? "Song Radio" : "Related Music",
            systemImage: request == .radio(track)
              ? "dot.radiowaves.left.and.right" : "square.stack.3d.up"
          )
          .font(.headline).foregroundStyle(palette.accent)
          Text(verbatim: track.title).font(.largeTitle.bold()).lineLimit(1)
          Text(verbatim: track.artist).foregroundStyle(.secondary).lineLimit(1)
          if case .radio = request, case .tracks(let tracks) = page?.shelves.first?.content {
            PlayActions(tracks: tracks)
          }
        }
      }
    case .browse(let target):
      VStack(alignment: .leading, spacing: 16) {
        if request == .explore
          || (page?.moods.isEmpty == true && !(request == .home && workspace.account.connected))
        {
          Text(request == .explore ? "Explore" : "Home")
            .font(.system(size: 29, weight: .bold))
        }
        if let page, !page.moods.isEmpty {
          ScrollView(.horizontal) {
            HStack(spacing: 8) {
              ForEach(page.moods.indices, id: \.self) { i in
                let mood = page.moods[i]
                let selected = target == mood.browse
                Button {
                  workspace.route = selected ? .section(.home) : .music(.browse(mood.browse))
                } label: {
                  HStack(spacing: 5) {
                    if selected { Image(systemName: "xmark").font(.caption2) }
                    Text(verbatim: mood.title).lineLimit(1)
                  }
                  .font(.system(size: 13, weight: .medium))
                  .padding(.horizontal, 15).frame(height: 32)
                  .background(
                    selected ? palette.accent : Color.primary.opacity(0.065),
                    in: RoundedRectangle(
                      cornerRadius: palette.theme == .material ? 11 : 16, style: .continuous)
                  )
                  .foregroundStyle(selected ? palette.onAccent : .primary)
                }
                .buttonStyle(.plain)
              }
            }
          }
          .scrollIndicators(.never, axes: .horizontal)
        }
      }
    case .search(let query, let filter):
      VStack(alignment: .leading, spacing: 15) {
        Text(verbatim: query).lineLimit(1).font(.largeTitle.bold())
        ScrollView(.horizontal) {
          Picker(
            "Search",
            selection: Binding(
              get: { filter },
              set: {
                workspace.route = .music(.search(query, $0))
              })
          ) {
            ForEach(Filter.allCases, id: \.self) { f in Text(f.title).tag(f) }
          }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }.scrollIndicators(.never)
      }
    case .collection(let link):
      CollectionHeader(link: link, artwork: page?.artwork, subtitle: page?.subtitle) {
        if link.isArtist {
          ArtistActions(artist: link)
        } else if case .tracks(let tracks) = page?.shelves.first?.content {
          PlayActions(tracks: tracks)
        }
      }
    }
  }

  private func more() {
    guard let cursor = page?.continuation, !pending else { return }
    pending = true
    error = nil
    let id = currentID
    moreTask = Task {
      defer { if id == currentID { pending = false } }
      do {
        let more = try await workspace.player.client.load(request, continuation: cursor)
        guard !Task.isCancelled, id == currentID, var updated = page else { return }
        for shelf in more.shelves {
          if expanded(0), !updated.shelves.isEmpty {
            switch (updated.shelves[0].content, shelf.content) {
            case (.tracks(let a), .tracks(let b)):
              if case .radio = request {
                var seen = Set(a.map(\.id))
                updated.shelves[0].content = .tracks(a + b.filter { seen.insert($0.id).inserted })
              } else {
                updated.shelves[0].content = .tracks(a + b)
              }
            case (.collections(let a), .collections(let b)):
              updated.shelves[0].content = .collections(a + b)
            default: updated.shelves.append(shelf)
            }
          } else {
            updated.shelves.append(shelf)
          }
        }
        updated.continuation = more.shelves.isEmpty ? nil : more.continuation
        workspace.remember(updated, for: request)
        page = updated
      } catch {
        if !Task.isCancelled { self.error = error.localizedDescription }
      }
    }
  }
}
