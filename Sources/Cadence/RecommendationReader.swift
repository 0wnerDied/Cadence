import Music
import WebKit

@MainActor final class RecommendationReader {
  struct Batch {
    let shelves: [Shelf]
    let next: Int?
  }

  private var page: MusicPage?
  private let batchSize = 4

  func close() {
    page?.close()
    page = nil
  }

  func read(from offset: Int, store: WKWebsiteDataStore) async throws -> Batch {
    if offset == 0 {
      close()
      guard let url = URL(string: "https://music.youtube.com/") else {
        throw MusicError.invalidResponse
      }
      let page = MusicPage(url: url, store: store)
      // Give a full row of desktop artwork room to enter the site's viewport.
      page.view.setFrameSize(NSSize(width: 1820, height: 1220))
      self.page = page
      page.openSuspended(readWhenCommitted: true)
    }
    guard let page else { throw CancellationError() }
    let deadline = ContinuousClock.now.advanced(by: .seconds(35))
    while ContinuousClock.now < deadline {
      try Task.checkCancellation()
      switch page.state {
      case .failed: throw LoginFailure.unavailable
      case .signIn: throw LoginFailure.signedOut
      case .loading: break
      case .ready:
        let response = try await page.view.callAsyncJavaScript(
          Self.readSections, arguments: ["start": offset, "limit": batchSize],
          in: nil, contentWorld: .defaultClient)
        try Task.checkCancellation()
        if let data = response as? [String: Any] {
          if data["signedOut"] as? Bool == true { throw LoginFailure.signedOut }
          guard let blocks = data["blocks"] as? [[String: Any]], blocks.count <= batchSize,
            let end = data["end"] as? Int, end >= offset, end - offset == blocks.count,
            let more = data["more"] as? Bool, !more || end > offset
          else { throw MusicError.invalidResponse }
          let shelves = blocks.flatMap { block -> [Shelf] in
            guard let title = block["title"] as? String,
              let items = block["items"] as? [[String: String]]
            else { return [] }
            return Shelf.recommendations(title: title, rows: items)
          }
          if !more { close() }
          return Batch(shelves: shelves, next: more ? end : nil)
        }
      }
      try await Task.sleep(for: .milliseconds(250))
    }
    throw URLError(.timedOut)
  }

  private static let readSections = """
    if (location.origin !== 'https://music.youtube.com' || location.pathname !== '/') return null;
    const visible = e => e?.getClientRects().length && getComputedStyle(e).visibility !== 'hidden';
    const nav = document.querySelector('ytmusic-nav-bar');
    if (visible(nav?.querySelector('a[href*="/ServiceLogin"], a[href*="/signin"]'))) return {signedOut:true};
    if (!visible(nav?.querySelector('ytmusic-settings-button img, #avatar-btn img, #avatar img'))) return null;
    const root = document.querySelector('ytmusic-browse-response');
    if (!root) return null;
    const sections = [...root.querySelectorAll('ytmusic-carousel-shelf-renderer')].filter(visible);
    const hasMore = () => !!root.querySelector('#continuations > *, ytmusic-continuation-item-renderer')
      || visible(root.querySelector('#continuation')) === true;
    if (start >= sections.length) {
      if (start && !hasMore()) return {blocks:[], end:start, more:false};
      sections.at(-1)?.scrollIntoView({block:'end'});
      return null;
    }
    const end = Math.min(start + limit, sections.length);
    const blocks = [];
    for (const section of sections.slice(start,end)) {
      const header = section.querySelector('ytmusic-carousel-shelf-basic-header-renderer');
      const title = header?.querySelector('.title')?.innerText.trim() || '';
      const items = [];
      blocks.push({title, items});
      if (!title || header.querySelector('a[href*="FEmusic_library"], a[href*="/library"]')) continue;
      const cards = section.querySelectorAll('ytmusic-two-row-item-renderer, ytmusic-responsive-list-item-renderer');
      const art = [...section.querySelectorAll('ytmusic-two-row-item-renderer img')].slice(0,80);
      const missing = img => !img.src.startsWith('https://') && !img.currentSrc?.startsWith('https://');
      if (art.some(missing)) {
        const middle = Math.floor(art.length / 2);
        art[middle].scrollIntoView({behavior:'instant',block:'center',inline:'center'});
        await new Promise(resolve => setTimeout(resolve,200));
      }
      for (const card of cards) {
        if (items.length >= 80) break;
        const a = card.querySelector('.title a[href], a.title[href]')
          || card.querySelector('a[href*="/watch?"]');
        const name = card.querySelector('.title, #title')?.innerText.trim() || a?.innerText.trim();
        if (!a || !name) continue;
        const link = new URL(a.href);
        if (link.origin !== location.origin) continue;
        const artist = card.querySelector('.secondary-flex-columns .flex-column, .subtitle');
        const img = card.querySelector('img');
        const src = img?.src?.startsWith('https://') ? img.src : img?.currentSrc || '';
        const id = link.pathname === '/watch' && link.searchParams.get('v');
        const image = src.startsWith('https://') ? src
          : id ? 'https://i.ytimg.com/vi/' + encodeURIComponent(id) + '/hqdefault.jpg' : '';
        items.push({href:a.href, title:name, subtitle:artist?.innerText.trim() ?? '',
          image, time:card.querySelector('.fixed-column')?.innerText.trim() ?? ''});
      }
    }
    const more = end < sections.length || hasMore();
    if (more) sections[end-1].scrollIntoView({block:'end'});
    return {blocks,end,more};
    """
}
