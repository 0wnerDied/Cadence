import Music

extension LibraryReader {
  private typealias Carousel = (title: String, rows: [[String: String]])

  func recommendations(on page: MusicPage, from offset: Int) async throws -> Batch {
    let batchSize = 4
    let data = try await page.read(
      Self.readSections, arguments: ["start": offset, "limit": batchSize])
    guard let blocks = data["blocks"] as? [[String: Any]], blocks.count <= batchSize,
      let end = data["end"] as? Int, end >= offset, end - offset == blocks.count,
      let more = data["more"] as? Bool, !more || end > offset
    else { throw MusicError.invalidResponse }
    let carousels = blocks.compactMap { block -> Carousel? in
      guard let title = block["title"] as? String,
        let items = block["items"] as? [[String: String]]
      else { return nil }
      return (title, items)
    }
    if !more { close() }
    let shelves = try await Self.decodeShelves(carousels)
    try Task.checkCancellation()
    return Batch(items: .shelves(shelves), next: more ? end : nil, editable: false)
  }

  private nonisolated static func decodeShelves(_ carousels: [Carousel]) async throws -> [Shelf] {
    try carousels.flatMap { carousel in
      try Task.checkCancellation()
      return Shelf.recommendations(title: carousel.title, rows: carousel.rows)
    }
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
