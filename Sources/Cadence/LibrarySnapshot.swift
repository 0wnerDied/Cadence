import Foundation
import Music

struct LibrarySnapshot {
  let avatar: URL?
  let playlists: [CollectionLink]

  init?(_ page: [String: Any]) {
    guard let source = page["avatar"] as? String, !source.isEmpty,
      let rows = page["playlists"] as? [[String: String]]
    else { return nil }
    avatar = CollectionLink.artworkURL(source)
    var seen = Set<String>()
    playlists = rows.prefix(500).compactMap { row in
      guard let id = row["id"], let title = row["title"],
        let link = CollectionLink.playlist(id: id, title: title, image: row["image"]),
        seen.insert(id).inserted
      else { return nil }
      return link
    }
  }

  // Inspect only the rendered music page in an isolated JavaScript world.
  static let read = """
    if (location.origin !== 'https://music.youtube.com' || location.pathname !== '/library/playlists') return null;
    const visible = element => element.getClientRects().length && getComputedStyle(element).visibility !== 'hidden';
    const nav = document.querySelector('ytmusic-nav-bar');
    if (!nav) return null;
    const signIn = nav.querySelector('a[href^="https://accounts.google.com/ServiceLogin"], a[href*="/signin"]');
    if (signIn && visible(signIn)) return { signedOut: true };
    const avatar = [...nav.querySelectorAll('ytmusic-settings-button img, #avatar-btn img, #avatar img')]
      .find(image => visible(image) && (image.currentSrc || image.getAttribute('src')));
    if (!avatar) return null;
    const playlists = [];
    for (const link of document.querySelectorAll('ytmusic-browse-response a[href*="playlist?list="]')) {
      if (playlists.length >= 500) break;
      if (!visible(link)) continue;
      const url = new URL(link.href, location.href);
      if (url.origin !== location.origin || url.pathname !== '/playlist') continue;
      const id = url.searchParams.get('list');
      const row = link.closest('ytmusic-two-row-item-renderer, ytmusic-responsive-list-item-renderer');
      const title = link.innerText.trim() || row?.querySelector('.title')?.innerText.trim();
      if (!id || !title) continue;
      const img = row?.querySelector('img');
      playlists.push({ id, title, image: img?.currentSrc || img?.src || '' });
    }
    const grid = document.querySelector('ytmusic-browse-response ytmusic-grid-renderer');
    const empty = [...document.querySelectorAll('ytmusic-browse-response ytmusic-message-renderer')].some(visible)
      || (grid && grid.getAttribute('aria-busy') !== 'true'
        && grid.querySelectorAll('ytmusic-two-row-item-renderer').length === 1
        && [...grid.querySelectorAll('.title a[href="#"]')].some(visible));
    return { avatar: avatar.currentSrc || avatar.src, playlists, empty };
    """
}
