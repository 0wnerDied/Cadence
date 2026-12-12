import Foundation

/// Keep the service's ranking separate from additional releases by the artist.
public struct ArtistSongs: Sendable {
  public private(set) var tracks: [Track] = []
  public private(set) var rankedCount = 0
  public var hasMoreRanked: Bool { ranking != nil }
  public var hasMore: Bool { nextRequest != nil }

  private var ranking: Browse?
  private var directories: [Browse] = []
  private var releases: [CollectionLink] = []
  private var releaseIndex = 0
  private var seenReleases: Set<String> = []
  private var seenTracks: Set<String> = []
  private var cursor: Cursor?
  private var visited: Set<String> = []

  public init(page: Page) {
    if let songs = page.shelves.first(where: \.songList), case .tracks(let preview) = songs.content
    {
      ranking = songs.more
      if ranking == nil {
        append(preview)
        rankedCount = tracks.count
      }
    }
    for shelf in page.shelves {
      guard case .collections(let links) = shelf.content else { continue }
      if let target = shelf.more, target.id.hasPrefix("MPAD"), !directories.contains(target) {
        directories.append(target)
      }
      addReleases(links)
    }
  }

  private var nextRequest: Request? {
    if let ranking { return .browse(ranking) }
    if let directory = directories.first { return .browse(directory) }
    if releases.indices.contains(releaseIndex) { return .collection(releases[releaseIndex]) }
    return nil
  }

  private mutating func addReleases(_ links: [CollectionLink]) {
    for link in links
    where link.browse.id.hasPrefix("MPRE") && seenReleases.insert(link.browse.id).inserted {
      releases.append(link)
    }
  }

  private mutating func append(_ items: [Track]) {
    for item in items where seenTracks.insert(item.id).inserted { tracks.append(item) }
  }

  public mutating func loadNext(using client: MusicClient) async throws {
    guard let request = nextRequest else { return }
    let page = try await client.load(request, continuation: cursor)
    try Task.checkCancellation()
    consume(page)
  }

  mutating func consume(_ page: Page) {
    guard let request = nextRequest else { return }
    if ranking == nil, !directories.isEmpty {
      for shelf in page.shelves {
        if case .collections(let links) = shelf.content { addReleases(links) }
      }
    } else {
      for shelf in page.shelves {
        guard case .tracks(let tracks) = shelf.content else { continue }
        // Album pages can also contain unrelated recommendations.
        if case .collection = request, cursor == nil, !shelf.songList { continue }
        append(tracks)
        break
      }
      if ranking != nil { rankedCount = tracks.count }
    }
    if let next = page.continuation, visited.insert(next.token).inserted {
      cursor = next
      return
    }
    cursor = nil
    visited.removeAll()
    if ranking != nil {
      ranking = nil
    } else if !directories.isEmpty {
      directories.removeFirst()
    } else {
      releaseIndex += 1
    }
  }
}

extension Page {
  public func matchingArtist(query: String, filter: Filter) -> CollectionLink? {
    switch (filter, shelves.first?.content) {
    case (.artists, .collections(let links)):
      return links.first(where: \.isArtist)
    case (.songs, .tracks(let tracks)):
      let sample = tracks.prefix(10)
      let links = sample.compactMap(\.artistLink)
      guard !links.isEmpty else { return nil }
      let name = Self.normalized(query)
      if let match = links.first(where: { Self.normalized($0.title) == name }) {
        return match
      }
      // Localized artist names and aliases can differ from the typed name.
      guard sample.count >= 4 else { return nil }
      let groups = Dictionary(grouping: links, by: { $0.browse.id })
      return groups.values.first { $0.count * 4 >= sample.count * 3 }?.first
    default: return nil
    }
  }

  private static func normalized(_ name: String) -> String {
    let text =
      name.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? name
    return text.folding(
      options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current
    )
    .filter { !$0.isWhitespace }
  }
}
