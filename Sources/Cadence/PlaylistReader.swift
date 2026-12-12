import Music
import WebKit

@MainActor final class PlaylistReader {
  struct Batch {
    let tracks: [Track]
    let next: Int?
  }

  private var page: MusicPage?
  private let batchSize = 100

  func close() {
    page?.close()
    page = nil
  }

  func read(_ link: CollectionLink, from offset: Int, store: WKWebsiteDataStore) async throws
    -> Batch
  {
    guard let url = link.playlistURL else { throw MusicError.invalidResponse }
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
            "list": String(link.browse.id.dropFirst(2)), "start": offset, "limit": batchSize,
          ],
          in: nil, contentWorld: .defaultClient)
        try Task.checkCancellation()
        if let data = response as? [String: Any] {
          if data["signedOut"] as? Bool == true { throw LoginFailure.signedOut }
          guard let rows = data["tracks"] as? [[String: String]], rows.count <= batchSize,
            let end = data["end"] as? Int, end >= offset, end - offset <= batchSize,
            let more = data["more"] as? Bool, !more || end > offset
          else { throw MusicError.invalidResponse }
          let tracks = rows.compactMap { row -> Track? in
            guard let id = row["id"], let title = row["title"] else { return nil }
            return Track.fromMusicPage(
              id: id, title: title, artist: row["artist"] ?? "", image: row["image"],
              album: row["album"], time: row["time"])
          }
          if end > offset && tracks.isEmpty && !more { throw MusicError.invalidResponse }
          if !more { close() }
          return Batch(tracks: tracks, next: more ? end : nil)
        }
      }
      try await Task.sleep(for: .milliseconds(250))
    }
    throw URLError(.timedOut)
  }

  // Advance by rendered row, including unavailable songs and repeated entries.
  private static let readRows = """
    if (location.origin !== 'https://music.youtube.com' || location.pathname !== '/playlist'
      || new URL(location.href).searchParams.get('list') !== list) return null;
    const visible = el => el?.getClientRects().length && getComputedStyle(el).visibility !== 'hidden';
    const nav = document.querySelector('ytmusic-nav-bar');
    if (visible(nav?.querySelector('a[href*="/ServiceLogin"], a[href*="/signin"]')))
      return {signedOut: true};
    const shelf = document.querySelector('ytmusic-playlist-shelf-renderer');
    const rows = shelf?.querySelectorAll('ytmusic-responsive-list-item-renderer');
    if (!rows?.length) {
      if (visible(document.querySelector('ytmusic-browse-response ytmusic-message-renderer')))
        return {tracks: [], end: 0, more: false};
      return null;
    }
    if (start >= rows.length) {
      rows[rows.length - 1].scrollIntoView({block:'start'});
      return null;
    }
    const tracks = [];
    const end = Math.min(rows.length, start + limit);
    for (let i = start; i < end; i++) {
      const row = rows[i];
      const song = row.querySelector('.title a[href*="watch?"]');
      if (!visible(song)) continue;
      const url = new URL(song.href);
      if (url.origin !== location.origin || url.pathname !== '/watch') continue;
      const id = url.searchParams.get('v');
      const title = song.innerText.trim();
      if (!id || !title) continue;
      const cols = row.querySelectorAll('.secondary-flex-columns .flex-column');
      const image = row.querySelector('img');
      const source = image?.currentSrc || image?.src || '';
      // Offscreen rows have a transparent data URL until the site loads their artwork.
      const cover = source.startsWith('https:') ? source
        : 'https://i.ytimg.com/vi/' + encodeURIComponent(id) + '/hqdefault.jpg';
      tracks.push({id, title, artist: cols[0]?.innerText.trim() ?? '',
        album: cols[1]?.innerText.trim() ?? '', image: cover,
        time: row.querySelector('.fixed-column')?.innerText.trim() ?? ''});
    }
    const more = end < rows.length || !!shelf.querySelector('#continuations > *, ytmusic-continuation-item-renderer')
      || !!visible(shelf.querySelector('#continuation'));
    return {tracks, end, more};
    """
}
