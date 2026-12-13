import Music
import Playback
import SwiftUI

enum Destination: CaseIterable, Hashable {
  case home, explore, favorites, history, account

  var title: LocalizedStringKey {
    switch self {
    case .home: "Home"
    case .explore: "Explore"
    case .favorites: "Liked Songs"
    case .history: "Recently Played"
    case .account: "Account"
    }
  }

  var icon: String {
    switch self {
    case .home: "house"
    case .explore: "safari"
    case .favorites: "heart"
    case .history: "clock.arrow.circlepath"
    case .account: "person.crop.circle"
    }
  }
}

enum Route: Hashable {
  case section(Destination)
  case music(Request)
  case accountPlaylist(CollectionLink)
  case artistSongs(CollectionLink)

  var playlist: CollectionLink? {
    if case .accountPlaylist(let link) = self { return link }
    return nil
  }

  var canRefresh: Bool {
    if case .accountPlaylist = self { return true }
    if case .artistSongs = self { return true }
    return request != nil
  }

  var request: Request? {
    switch self {
    case .section(.home): .home
    case .section(.explore): .explore
    case .music(let request): request
    default: nil
    }
  }
}

enum Panel: String, Identifiable {
  case queue, lyrics
  var id: String { rawValue }
}

enum TrackSource {
  case youtubeMusic, mac
}

@MainActor @Observable final class Workspace {
  let account: Account
  let editor = AccountEditor()
  let lyrics = LyricsStore()
  let playback: MusicOutput
  let player: Player
  private let pressure = DispatchSource.makeMemoryPressureSource(
    eventMask: [.normal, .warning, .critical], queue: .main)

  init(account: Account = Account(), library: Library = Library()) {
    self.account = account
    playback = MusicOutput(account: account)
    let output = AudioOutput(website: playback) { [weak account] in account?.connected == true }
    player = Player(client: MusicClient(), library: library, output: output)
    account.disconnected = { [weak player, weak editor] in
      editor?.reset()
      player?.disconnectAccount()
    }
    pressure.setEventHandler { [weak self] in
      guard let self else { return }
      handleMemoryPressure(pressure.data)
    }
    pressure.activate()
  }

  func handleMemoryPressure(_ level: DispatchSource.MemoryPressureEvent) {
    if level.contains(.warning) || level.contains(.critical) {
      Artwork.purgeCache()
      cached.removeAll()
      recent.removeAll()
      account.profile?.clearPreviews()
      artists.discardCachedSongs()
      player.preloadingSuspended = true
    } else if level.contains(.normal) {
      player.preloadingSuspended = false
    }
  }

  var route: Route = .section(.home)
  var forYou = false
  var librarySection = LibrarySection.playlists
  var favoritesSource = TrackSource.youtubeMusic
  var historySource = TrackSource.youtubeMusic
  var canRefresh: Bool {
    switch route {
    case .section(.favorites): account.connected && favoritesSource == .youtubeMusic
    case .section(.history): account.connected && historySource == .youtubeMusic
    default: route.canRefresh
    }
  }
  var path: [Route] = []
  var ahead: [Route] = []
  var search = ""
  var focusSearch = false
  var keyboardNavigation = false
  var panel: Panel?
  var nowPlaying: Panel?
  var musicPage: MusicPage?
  var queueNotice: QueueNotice?

  func enqueue(_ tracks: [Track], at position: Player.QueuePosition) {
    guard !tracks.isEmpty, !player.queue.isEmpty else { return }
    player.enqueue(tracks, at: position)
    queueNotice = QueueNotice(position: position, count: tracks.count, queueID: player.queueID)
  }

  func expandPlayer() {
    guard player.current != nil else { return }
    focusSearch = false
    nowPlaying = panel ?? .queue
  }

  func collapsePlayer() {
    playback.showingSite = false
    nowPlaying = nil
  }

  func openMusic(_ url: URL) {
    guard musicPage == nil, account.login == nil, !account.signingOut else { return }
    if playback.page != nil, player.current?.shareURL == url {
      playback.showingSite = true
      return
    }
    player.disconnectAccount()
    account.requireSignIn { [weak self] result in
      guard let self, case .success = result else { return }
      player.releaseMediaKeys()
      musicPage = MusicPage(url: url, store: account.store)
    }
  }

  var reload = UUID()
  let artists = ArtistLibrary()
  @ObservationIgnored private var cached: [Request: Page] = [:]
  @ObservationIgnored private var recent: [Request] = []

  var selection: Destination? {
    if case .section(let section) = route { return section }
    if case .accountPlaylist = route { return .account }
    if case .music(.browse) = route { return .home }
    return nil
  }

  func forgetAccountViews() {
    forYou = false
    if case .accountPlaylist = route { route = .section(.account) }
    path.removeAll { $0.playlist != nil }
    ahead.removeAll { $0.playlist != nil }
  }

  func select(_ destination: Destination) {
    focusSearch = false
    visit(.section(destination))
    if destination == .account && !account.connected {
      account.signIn()
    }
  }

  func visit(_ next: Route) {
    collapsePlayer()
    guard next != route else { return }
    ahead.removeAll()
    path.append(route)
    if path.count > 40 { path.removeFirst() }
    route = next
    syncSearch()
  }

  func back() {
    if nowPlaying != nil {
      collapsePlayer()
      return
    }
    guard let prior = path.popLast() else { return }
    ahead.append(route)
    route = prior
    syncSearch()
  }

  func forward() {
    collapsePlayer()
    guard let next = ahead.popLast() else { return }
    path.append(route)
    route = next
    syncSearch()
  }

  func submit() {
    let input = search.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !input.isEmpty else { return }
    search = input
    player.library.rememberSearch(input)
    if case .music(.search(_, let filter)) = route {
      visit(.music(.search(input, filter)))
    } else {
      visit(.music(.search(input, .songs)))
    }
    focusSearch = false
  }

  private func syncSearch() {
    if case .music(.search(let input, _)) = route { search = input } else { search = "" }
  }

  func show(_ link: CollectionLink) {
    if account.connected, link.playlistURL != nil,
      route == .section(.account) || (route == .section(.home) && forYou)
    {
      visit(.accountPlaylist(link))
    } else {
      visit(.music(.collection(link)))
    }
  }

  func toggle(_ requested: Panel) {
    if nowPlaying != nil {
      nowPlaying = requested
    } else {
      panel = panel == requested ? nil : requested
    }
  }

  func refresh() {
    account.profile?.clearPreviews()
    if let request = route.request { cached[request] = nil }
    if case .artistSongs(let link) = route { cached[.collection(link)] = nil }
    artists.reset()
    reload = UUID()
  }

  func page(for request: Request) async throws -> Page {
    if let saved = cached[request] { return saved }
    var page = try await player.client.load(request)
    if case .browse = request, request != .explore,
      let covers = page.shelves.firstIndex(where: {
        if case .collections(let links) = $0.content { return links.count >= 3 }
        return false
      }), covers != 0
    {
      let shelf = page.shelves.remove(at: covers)
      page.shelves.insert(shelf, at: 0)
    }
    try Task.checkCancellation()
    remember(page, for: request)
    return page
  }

  func remember(_ page: Page, for request: Request) {
    recent.removeAll { $0 == request }
    recent.append(request)
    if recent.count > 12 { cached[recent.removeFirst()] = nil }
    cached[request] = page
  }
}
