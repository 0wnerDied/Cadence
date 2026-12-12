import Music
import SwiftUI
import WebKit

@MainActor @Observable final class Account {
  private let store: WKWebsiteDataStore
  private let defaults: UserDefaults
  private static let restoreKey = "restoreMusicLibrary"

  private(set) var profile: LibrarySnapshot?
  private(set) var error: LoginFailure?
  private(set) var signingOut = false
  private var browser: LoginBrowser?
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
          profile = nil
          defaults.removeObject(forKey: Self.restoreKey)
        }
        error = failure
      }
    }
  }

  func cancelLogin() {
    guard let login else { return }
    login.stop()
    browser = nil
  }

  func signOut() {
    guard !signingOut else { return }
    signingOut = true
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

struct AccountView: View {
  @Environment(Workspace.self) private var workspace
  @State private var confirm = false

  var body: some View {
    let account = workspace.account
    VStack(spacing: 20) {
      if account.canSignOut {
        HStack(spacing: 12) {
          if let avatar = account.profile?.avatar { Artwork(url: avatar, size: 46, round: true) }
          VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: "YouTube Music").font(.largeTitle.bold())
            if account.connected {
              Label("Signed in", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.secondary).font(.callout)
            }
          }
          Spacer()
          if account.connected {
            Button("Refresh", systemImage: "arrow.clockwise") { account.refresh() }
              .disabled(account.refreshing)
          }
          Button("Sign Out") { confirm = true }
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
        if profile.playlists.isEmpty {
          ContentUnavailableView("No playlists found", systemImage: "music.note.list")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          ScrollView {
            LazyVGrid(
              columns: [GridItem(.adaptive(minimum: 180), spacing: 16, alignment: .top)],
              spacing: 22
            ) {
              ForEach(profile.playlists, id: \.browse) { link in
                CollectionTile(link: link, size: 180)
              }
            }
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
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .padding(28)
    .disabled(account.signingOut)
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
            .labelStyle(.iconOnly)
        }
        Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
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
