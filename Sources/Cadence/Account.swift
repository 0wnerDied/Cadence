import Music
import Playback
import SwiftUI
import WebKit

@MainActor @Observable final class Account: PlaybackAccount {
  let store: WKWebsiteDataStore
  private let defaults: UserDefaults
  private static let restoreKey = "restoreMusicLibrary"

  private(set) var profile: LibrarySnapshot? {
    willSet { profile?.avatarLoad?.cancel() }
  }
  private(set) var error: LoginFailure?
  private(set) var signingOut = false
  private var browser: LoginBrowser?
  @ObservationIgnored var disconnected: (() -> Void)?
  typealias Ready = @MainActor (Result<Void, Error>) -> Void
  @ObservationIgnored private var pending: Ready?
  var login: LoginBrowser? { browser?.purpose == .signIn ? browser : nil }
  var connected: Bool { profile != nil }
  var refreshing: Bool { browser?.purpose == .restore }
  var canSignOut: Bool { connected || defaults.bool(forKey: Self.restoreKey) }

  init(store: WKWebsiteDataStore = .default(), defaults: UserDefaults = .standard) {
    self.store = store
    self.defaults = defaults
  }

  func restore() {
    if !connected && defaults.bool(forKey: Self.restoreKey) { refresh() }
  }

  func signIn() { start(.signIn) }
  func refresh() { start(.restore) }

  func requireSignIn(_ ready: @escaping Ready) {
    guard !signingOut else { return ready(.failure(CancellationError())) }
    if connected { return ready(.success(())) }
    pending = ready
    if browser == nil { start(canSignOut ? .restore : .signIn) }
  }

  func cancelPendingPlayback() { pending = nil }

  func sessionExpired() {
    profile = nil
    defaults.removeObject(forKey: Self.restoreKey)
    error = .signedOut
    if pending == nil { disconnected?() }
  }

  private func start(_ purpose: LoginBrowser.Purpose) {
    guard browser == nil, !signingOut else { return }
    error = nil
    let session = LoginBrowser(purpose, store: store)
    browser = session
    session.start { [weak self, weak session] result in
      guard let self, let session, browser === session else { return }
      browser = nil
      switch result {
      case .success(let snapshot):
        profile = snapshot
        defaults.set(true, forKey: Self.restoreKey)
      case .failure(let failure):
        if case .signedOut = failure {
          sessionExpired()
          if purpose == .restore, pending != nil {
            start(.signIn)
            return
          }
        }
        error = failure
      }
      let callback = pending
      pending = nil
      callback?(result.map { _ in () }.mapError { $0 as Error })
    }
  }

  func cancelLogin() {
    guard let login else { return }
    login.stop()
    browser = nil
    let callback = pending
    pending = nil
    callback?(.failure(CancellationError()))
  }

  func signOut() {
    guard !signingOut else { return }
    signingOut = true
    disconnected?()
    browser?.stop()
    browser = nil
    profile = nil
    error = nil
    defaults.removeObject(forKey: Self.restoreKey)
    Task {
      await store.removeData(
        ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
      signingOut = false
    }
  }
}

enum LibrarySection: CaseIterable {
  case playlists, songs, albums, artists
  var title: LocalizedStringKey {
    switch self {
    case .playlists: "Playlists"
    case .songs: "Songs"
    case .albums: "Albums"
    case .artists: "Artists"
    }
  }
  var feed: LibraryFeed? {
    switch self {
    case .playlists: nil
    case .songs: .songs
    case .albums: .albums
    case .artists: .artists
    }
  }
}

struct LibraryGrid: View {
  let links: [CollectionLink]
  var body: some View {
    LazyVGrid(
      columns: [GridItem(.adaptive(minimum: 180), spacing: 16, alignment: .top)],
      spacing: 22
    ) {
      ForEach(links, id: \.browse) { link in
        CollectionTile(link: link, size: 180)
      }
    }
  }
}

struct AccountView: View {
  @Environment(\.palette) private var palette
  @Environment(Workspace.self) private var workspace
  @State private var confirm = false

  var body: some View {
    @Bindable var workspace = workspace
    let account = workspace.account
    VStack(spacing: 20) {
      if account.canSignOut {
        HStack(spacing: 12) {
          Artwork(url: account.profile?.avatar, size: 52, kind: .avatar)
            .id(account.profile.map(ObjectIdentifier.init))
          VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: "YouTube Music").font(palette.theme.heading)
            if account.connected {
              Label("Signed in", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.secondary).font(.callout)
            }
          }
          .fixedSize()
          Spacer(minLength: 0)
          ViewThatFits(in: .horizontal) {
            accountActions.actionButton()
            accountActions.iconButton()
          }
          .confirmationDialog("Remove this Mac’s Cadence web sign-in?", isPresented: $confirm) {
            Button("Sign Out", role: .destructive) { account.signOut() }
          }
        }
      }
      if account.refreshing || account.signingOut {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if let profile = account.profile {
        if let error = account.error {
          Text(verbatim: error.localizedDescription).foregroundStyle(.secondary)
        }
        NavigationTabs(
          title: "Library", selection: $workspace.librarySection, options: LibrarySection.allCases
        ) { Text($0.title) }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let feed = workspace.librarySection.feed {
          LibraryFeedView(source: feed).id(feed).id(workspace.reload)
        } else if profile.playlists.isEmpty {
          ContentUnavailableView("No playlists found", systemImage: "music.note.list")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          ScrollView {
            LibraryGrid(links: profile.playlists)
          }
        }
      } else {
        ContentUnavailableView {
          Label("Sign in to YouTube Music", systemImage: "person.crop.circle")
        } description: {
          if let error = account.error {
            Text(verbatim: error.localizedDescription)
          } else {
            Text("Sign in here to see your YouTube Music playlists.")
          }
        } actions: {
          Button("Sign In") { account.signIn() }
            .actionButton(prominent: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .padding(28)
    .disabled(account.signingOut)
  }

  private var accountActions: some View {
    let account = workspace.account
    return HStack(spacing: 10) {
      if account.connected {
        NewPlaylistButton().help("New Private Playlist")
        Button("Refresh", systemImage: "arrow.clockwise") {
          if workspace.librarySection == .playlists {
            account.refresh()
          } else {
            workspace.refresh()
          }
        }
        .help("Refresh")
        .disabled(account.refreshing || workspace.editor.busy)
      }
      Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right") { confirm = true }
        .help("Sign Out")
    }
    .fixedSize()
  }
}

struct LoginSheet: View {
  @Environment(\.dismiss) private var dismiss
  let browser: LoginBrowser

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Image(systemName: "lock.fill").foregroundStyle(.secondary)
        Text(verbatim: browser.host).font(.callout.weight(.medium))
        Spacer()
        if browser.showingForm {
          if browser.loading { ProgressView().controlSize(.small) }
          Button("Refresh", systemImage: "arrow.clockwise") { browser.view.reload() }
            .iconButton().help("Refresh")
        }
        Button("Close") { dismiss() }.actionButton().keyboardShortcut(.cancelAction)
      }.padding(14)
      Divider()
      ZStack {
        WebLoginView(browser: browser)
          .opacity(browser.showingForm ? 1 : 0)
          .allowsHitTesting(browser.showingForm)
          .accessibilityHidden(!browser.showingForm)
        if !browser.showingForm { ProgressView("Checking your YouTube Music library…") }
      }
    }
    .frame(width: 680, height: 570)
  }
}

private struct WebLoginView: NSViewRepresentable {
  let browser: LoginBrowser
  func makeNSView(context: Context) -> WKWebView { browser.view }
  func updateNSView(_ nsView: WKWebView, context: Context) {}
}
