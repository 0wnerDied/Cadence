import Music
import Playback
import SwiftUI

enum Destination: CaseIterable, Hashable {
  case home, explore, favorites, history

  var title: LocalizedStringKey {
    switch self {
    case .home: "Home"
    case .explore: "Explore"
    case .favorites: "Liked Songs"
    case .history: "Recently Played"
    }
  }

  var icon: String {
    switch self {
    case .home: "house.fill"
    case .explore: "safari.fill"
    case .favorites: "heart.fill"
    case .history: "clock.arrow.circlepath"
    }
  }
}

enum Route: Hashable {
  case section(Destination)
  case music(Request)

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

@MainActor @Observable final class Workspace {
  let player = Player(client: MusicClient(), library: Library())
  var route: Route = .section(.home)
  var path: [Route] = []
  var search = ""
  var focusSearch = false
  var panel: Panel?
  var reload = UUID()
  @ObservationIgnored private var cached: [Request: Page] = [:]
  @ObservationIgnored private var recent: [Request] = []

  var selection: Destination? {
    if case .section(let section) = route { return section }
    if case .music(.browse) = route { return .home }
    return nil
  }

  func visit(_ next: Route) {
    guard next != route else { return }
    path.append(route)
    if path.count > 40 { path.removeFirst() }
    route = next
    syncSearch()
  }

  func back() {
    guard let prior = path.popLast() else { return }
    route = prior
    syncSearch()
  }

  func submit() {
    let input = search.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !input.isEmpty else { return }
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

  func show(_ link: CollectionLink) { visit(.music(.collection(link))) }

  func toggle(_ requested: Panel) { panel = panel == requested ? nil : requested }

  func refresh() {
    if let request = route.request { cached[request] = nil }
    reload = UUID()
  }

  func page(for request: Request) async throws -> Page {
    if let saved = cached[request] { return saved }
    let page = try await player.client.load(request)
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
