import Foundation
import Music
import Observation

@MainActor @Observable final class LibrarySnapshot {
  private(set) var avatar: URL?
  @ObservationIgnored var avatarLoad: Task<Void, Never>?
  let playlists: [CollectionLink]

  // Scope native previews to this account snapshot. Never cache a WebKit
  // page, edit permission or pagination cursor with the visible rows.
  @ObservationIgnored private var previews: [LibraryFeed: LibraryReader.Batch.Items] = [:]

  func preview(for source: LibraryFeed) -> LibraryReader.Batch.Items? { previews[source] }

  func remember(_ items: LibraryReader.Batch.Items, for source: LibraryFeed) {
    if previews.count >= 8, previews[source] == nil { previews.removeAll() }
    previews[source] = items
  }

  func clearPreviews() { previews.removeAll() }

  init?(_ page: [String: Any]) {
    guard let source = page["avatar"] as? String,
      let rows = page["playlists"] as? [[String: String]]
    else { return nil }
    var seen = Set<String>()
    playlists = rows.prefix(500).compactMap { row in
      guard let id = row["id"], let title = row["title"],
        let link = CollectionLink.playlist(id: id, title: title, image: row["image"]),
        seen.insert(id).inserted
      else { return nil }
      return link
    }
    updateAvatar(source)
  }

  func updateAvatar(_ source: String) {
    if let url = CollectionLink.artworkURL(source) { avatar = url }
  }

  // The account button can contain a one-pixel GIF until its photo is ready.
  private static let navigation = """
    if (location.origin !== 'https://music.youtube.com' || location.pathname !== '/library/playlists') return null;
    const visible = element => element.getClientRects().length && getComputedStyle(element).visibility !== 'hidden';
    const nav = document.querySelector('ytmusic-nav-bar');
    if (!nav) return null;
    const signIn = nav.querySelector('a[href^="https://accounts.google.com/ServiceLogin"], a[href*="/signin"]');
    if (signIn && visible(signIn)) return { signedOut: true };
    const images = [...nav.querySelectorAll('ytmusic-settings-button img, #avatar-btn img, #avatar img')]
      .filter(img => visible(img) && (img.currentSrc || img.getAttribute('src')));
    if (!images.length) return null;
    const avatar = images.flatMap(img => [img.currentSrc, img.src])
      .find(src => src?.startsWith('https://') && src.length <= 2048) || '';
    """

  static let readAvatar = navigation + "return avatar;"

  static let read =
    navigation + """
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
      return { avatar, playlists, empty };
      """
}
