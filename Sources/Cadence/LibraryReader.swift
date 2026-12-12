import Music
import WebKit

enum LibraryFeed: Hashable {
  case playlist(CollectionLink)
  case songs, albums, artists, likes, history

  var isPlaylist: Bool {
    if case .playlist = self { return true }
    return false
  }

  var url: URL? {
    switch self {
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
    guard let url = source.url else { throw MusicError.invalidResponse }
    if offset == 0 {
      close()
      let page = MusicPage(url: url, store: store)
      self.page = page
      await page.view.setAllMediaPlaybackSuspended(true)
      try Task.checkCancellation()
      await page.open()
    }
    guard let page else { throw CancellationError() }
    for _ in 0..<100 {
      try Task.checkCancellation()
      switch page.state {
      case .signIn: throw LoginFailure.signedOut
      case .failed: throw LoginFailure.unavailable
      case .loading: break
      case .ready:
        let response = try await page.view.callAsyncJavaScript(
          Self.readRows,
          arguments: [
            "source": url.absoluteString, "start": offset, "limit": batchSize,
          ],
          in: nil, contentWorld: .defaultClient)
        try Task.checkCancellation()
        if let data = response as? [String: Any] {
          if data["signedOut"] as? Bool == true { throw LoginFailure.signedOut }
          guard let rows = data["rows"] as? [[String: String]], rows.count <= batchSize,
            let end = data["end"] as? Int, end >= offset, end - offset <= batchSize,
            let more = data["more"] as? Bool, !more || end > offset
          else { throw MusicError.invalidResponse }
          if !more { close() }
          let next = more ? end : nil
          if source == .albums || source == .artists {
            let links = rows.compactMap { row -> CollectionLink? in
              guard let id = row["id"], let title = row["title"] else { return nil }
              return CollectionLink.libraryItem(
                id: id, title: title, subtitle: row["subtitle"] ?? "", image: row["image"])
            }
            if end > offset && links.isEmpty && !more { throw MusicError.invalidResponse }
            return Batch(items: .collections(links), next: next, editable: false)
          }
          let tracks = rows.compactMap { row -> Track? in
            guard let id = row["id"], let title = row["title"] else { return nil }
            return Track.fromMusicPage(
              id: id, title: title, artist: row["artist"] ?? "", image: row["image"],
              album: row["album"], time: row["time"])
          }
          if end > offset && tracks.isEmpty && !more { throw MusicError.invalidResponse }
          return Batch(
            items: .tracks(tracks), next: next, editable: data["editable"] as? Bool == true)
        }
      }
      try await Task.sleep(for: .milliseconds(250))
    }
    throw URLError(.timedOut)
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
