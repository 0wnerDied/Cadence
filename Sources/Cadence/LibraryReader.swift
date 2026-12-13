import Music
import WebKit

enum LibraryFeed: Hashable {
  case playlist(CollectionLink)
  case songs, albums, artists, likes, history, recommendations

  var isPlaylist: Bool {
    if case .playlist = self { return true }
    return false
  }

  var url: URL? {
    switch self {
    case .recommendations: URL(string: "https://music.youtube.com/")
    case .playlist(let link): link.playlistURL
    case .songs: URL(string: "https://music.youtube.com/library/songs")
    case .albums: URL(string: "https://music.youtube.com/library/albums")
    case .artists: URL(string: "https://music.youtube.com/library/artists")
    case .likes: URL(string: "https://music.youtube.com/playlist?list=LM")
    case .history: URL(string: "https://music.youtube.com/history")
    }
  }
}

@MainActor final class LibraryReader {
  struct Batch {
    enum Items {
      case shelves([Shelf])
      case tracks([Track])
      case collections([CollectionLink])
    }
    let items: Items
    let next: Int?
    let editable: Bool
  }

  private var page: MusicPage?
  private let batchSize = 100

  func close() {
    page?.close()
    page = nil
  }

  func read(_ source: LibraryFeed, from offset: Int, store: WKWebsiteDataStore) async throws
    -> Batch
  {
    guard offset >= 0, let url = source.url else { throw MusicError.invalidResponse }
    if offset == 0 {
      close()
      let page = MusicPage(url: url, store: store)
      if source == .recommendations {
        // Fit a full row of artwork inside the lazy-loading viewport.
        page.view.setFrameSize(NSSize(width: 1820, height: 1220))
      }
      self.page = page
      page.openSuspended(readWhenCommitted: true)
    }
    guard let page else { throw CancellationError() }
    if source == .recommendations { return try await recommendations(on: page, from: offset) }
    let data = try await page.read(
      Self.readRows,
      arguments: ["source": url.absoluteString, "start": offset, "limit": batchSize])
    guard let rows = data["rows"] as? [[String: String]], rows.count <= batchSize,
      let end = data["end"] as? Int, end >= offset, end - offset <= batchSize,
      let more = data["more"] as? Bool, !more || end > offset
    else { throw MusicError.invalidResponse }
    if !more { close() }
    let next = more ? end : nil
    if source == .albums || source == .artists {
      let links = try await Self.decodeCollections(rows)
      try Task.checkCancellation()
      if end > offset && links.isEmpty && !more { throw MusicError.invalidResponse }
      return Batch(items: .collections(links), next: next, editable: false)
    }
    let tracks = try await Self.decodeTracks(rows)
    try Task.checkCancellation()
    if end > offset && tracks.isEmpty && !more { throw MusicError.invalidResponse }
    return Batch(
      items: .tracks(tracks), next: next, editable: data["editable"] as? Bool == true)
  }

  private nonisolated static func decodeCollections(_ rows: [[String: String]]) async throws
    -> [CollectionLink]
  {
    try rows.compactMap { row -> CollectionLink? in
      try Task.checkCancellation()
      guard let id = row["id"], let title = row["title"] else { return nil }
      return CollectionLink.libraryItem(
        id: id, title: title, subtitle: row["subtitle"] ?? "", image: row["image"])
    }
  }

  private nonisolated static func decodeTracks(_ rows: [[String: String]]) async throws -> [Track] {
    try rows.compactMap { row -> Track? in
      try Task.checkCancellation()
      guard let id = row["id"], let title = row["title"] else { return nil }
      return Track.fromMusicPage(
        id: id, title: title, artist: row["artist"] ?? "", image: row["image"],
        album: row["album"], time: row["time"])
    }
  }

  // Advance by rendered row, including unavailable songs and repeated entries.
  private static let readRows = """
    const target = new URL(source);
    if (location.origin !== 'https://music.youtube.com' || location.pathname !== target.pathname
      || new URL(location.href).searchParams.get('list') !== target.searchParams.get('list')) return null;
    const visible = el => el?.getClientRects().length && getComputedStyle(el).visibility !== 'hidden';
    const nav = document.querySelector('ytmusic-nav-bar');
    if (visible(nav?.querySelector('a[href*="/ServiceLogin"], a[href*="/signin"]')))
      return {signedOut: true};
    if (!visible(nav?.querySelector('ytmusic-settings-button img, #avatar-btn img, #avatar img'))) return null;
    const playlist = target.pathname === '/playlist';
    const header = document.querySelector('ytmusic-responsive-header-renderer, ytmusic-detail-header-renderer');
    const editable = playlist && [...(header?.querySelectorAll('button') || [])].some(button =>
      visible(button) && \(AccountControls.editLabels).includes(button.getAttribute('aria-label')));
    const history = target.pathname === '/history';
    const collection = !playlist && !history && target.pathname !== '/library/songs';
    const scope = playlist ? 'ytmusic-playlist-shelf-renderer'
      : history ? 'ytmusic-browse-response ytmusic-section-list-renderer'
      : 'ytmusic-browse-response :is(ytmusic-shelf-renderer, ytmusic-grid-renderer)';
    const shelf = [...document.querySelectorAll(scope)].find(visible);
    const rows = shelf?.querySelectorAll(history
      ? 'ytmusic-shelf-renderer ytmusic-responsive-list-item-renderer'
      : 'ytmusic-responsive-list-item-renderer, ytmusic-two-row-item-renderer');
    if (!rows?.length) {
      if (visible(document.querySelector('ytmusic-browse-response ytmusic-message-renderer')))
        return {rows: [], end: 0, more: false, editable};
      return null;
    }
    if (start >= rows.length) {
      rows[rows.length - 1].scrollIntoView({block:'start'});
      return null;
    }
    const items = [];
    const end = Math.min(rows.length, start + limit);
    for (let i = start; i < end; i++) {
      const row = rows[i];
      const img = row.querySelector('img');
      const artwork = img?.currentSrc || img?.src || '';
      if (collection) {
        const anchor = row.querySelector('.title a[href], a.title[href]');
        if (!visible(anchor)) continue;
        const url = new URL(anchor.href);
        if (url.origin !== location.origin) continue;
        const [,kind,id] = url.pathname.split('/');
        if (!['channel','browse'].includes(kind) || !id) continue;
        const subtitle = row.querySelector('.subtitle, .secondary-flex-columns')?.innerText.trim() ?? '';
        items.push({id,title:anchor.innerText.trim(),subtitle,image:artwork});
        continue;
      }
      const song = row.querySelector('.title a[href*="watch?"]');
      if (!visible(song)) continue;
      const url = new URL(song.href);
      if (url.origin !== location.origin || url.pathname !== '/watch') continue;
      const id = url.searchParams.get('v');
      const title = song.innerText.trim();
      if (!id || !title) continue;
      const cols = row.querySelectorAll('.secondary-flex-columns .flex-column');
      // Offscreen rows have a transparent data URL until the site loads their artwork.
      const cover = artwork.startsWith('https:') ? artwork
        : 'https://i.ytimg.com/vi/' + encodeURIComponent(id) + '/hqdefault.jpg';
      items.push({id, title, artist: cols[0]?.innerText.trim() ?? '',
        album: cols[1]?.innerText.trim() ?? '', image: cover,
        time: row.querySelector('.fixed-column')?.innerText.trim() ?? ''});
    }
    const more = end < rows.length || !!shelf.querySelector('#continuations > *, ytmusic-continuation-item-renderer')
      || !!visible(shelf.querySelector('#continuation'));
    return {rows:items, end, more, editable};
    """
}
