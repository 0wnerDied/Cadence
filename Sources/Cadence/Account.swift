import Music
import SwiftUI
import WebKit

@MainActor @Observable final class Account {
  var showingLogin = false
  private(set) var connected = false
  private(set) var playlists: [CollectionLink] = []
  private(set) var signingOut = false

  func accept(_ links: [CollectionLink]) {
    connected = true
    playlists = links
    showingLogin = false
  }

  func signOut() {
    guard !signingOut else { return }
    signingOut = true
    Task {
      await WKWebsiteDataStore.default().removeData(
        ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
      playlists.removeAll()
      connected = false
      signingOut = false
    }
  }
}

struct AccountView: View {
  @Environment(Workspace.self) private var workspace
  @State private var confirm = false

  var body: some View {
    let account = workspace.account
    VStack(alignment: .leading, spacing: 20) {
      HStack {
        Text(verbatim: "YouTube Music").font(.largeTitle.bold())
        Spacer()
        if account.connected {
          Button("Refresh", systemImage: "arrow.clockwise") { account.showingLogin = true }
          Button("Sign Out") { confirm = true }
            .confirmationDialog("Remove this Mac’s Cadence web sign-in?", isPresented: $confirm) {
              Button("Sign Out", role: .destructive) { account.signOut() }
            }
        }
      }
      if account.playlists.isEmpty {
        ContentUnavailableView {
          Label(
            account.connected ? "No playlists found" : "Sign in to YouTube Music",
            systemImage: "person.crop.circle")
        } description: {
          Text("Connect to view playlists. Playback uses public streams.")
        } actions: {
          Button(account.connected ? "Refresh" : "Sign In") { account.showingLogin = true }
            .buttonStyle(.borderedProminent)
        }
      } else {
        ScrollView {
          LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 180), spacing: 16, alignment: .top)], spacing: 22
          ) {
            ForEach(account.playlists, id: \.browse) { link in
              CollectionTile(link: link, size: 180)
            }
          }
        }
      }
    }
    .padding(28)
    .disabled(account.signingOut)
  }
}

struct LoginSheet: View {
  @Environment(Workspace.self) private var workspace
  @Environment(\.dismiss) private var dismiss
  @State private var browser = LoginBrowser()

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Image(systemName: "lock.fill").foregroundStyle(.secondary)
        Text(verbatim: browser.host).font(.callout.weight(.medium))
        Spacer()
        if browser.loading { ProgressView().controlSize(.small) }
        Button("Refresh", systemImage: "arrow.clockwise") { browser.reload() }.labelStyle(.iconOnly)
        Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
      }.padding(14)
      Divider()
      if let error = browser.error {
        Text(verbatim: error).textSelection(.enabled).foregroundStyle(.secondary).padding()
      }
      WebLoginView(browser: browser)
    }
    .frame(width: 680, height: 570)
    .onAppear {
      browser.start { links in
        workspace.account.accept(links)
        workspace.visit(.section(.account))
      }
    }
    .onDisappear { browser.stop() }
  }
}

private struct WebLoginView: NSViewRepresentable {
  let browser: LoginBrowser
  func makeNSView(context: Context) -> WKWebView { browser.view }
  func updateNSView(_ nsView: WKWebView, context: Context) {}
}

// WebKit owns the website session. Only read displayed playlist links from
// the library page, never any data on Google's authentication screens.
@Observable @MainActor private final class LoginBrowser: NSObject, WKNavigationDelegate {
  let view = WKWebView()
  var host = "accounts.google.com"
  var loading = false
  var error: String?
  @ObservationIgnored private var reading: Task<Void, Never>?
  @ObservationIgnored private var completion: (([CollectionLink]) -> Void)?
  private static let library = "https://music.youtube.com/library/playlists"

  func start(completion: @escaping ([CollectionLink]) -> Void) {
    self.completion = completion
    view.navigationDelegate = self
    var url = URLComponents(string: "https://accounts.google.com/ServiceLogin")
    url?.queryItems = [URLQueryItem(name: "continue", value: Self.library)]
    guard let login = url?.url else { return }
    view.load(URLRequest(url: login))
  }

  func reload() {
    if view.url != nil { view.reload() } else if let completion { start(completion: completion) }
  }

  func stop() {
    reading?.cancel()
    completion = nil
    view.navigationDelegate = nil
    view.stopLoading()
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
  ) {
    guard action.targetFrame?.isMainFrame != false else {
      decisionHandler(.allow)
      return
    }
    guard let url = action.request.url, url.scheme == "https", let name = url.host(),
      ["google.com", "youtube.com"].contains(where: { name == $0 || name.hasSuffix("." + $0) })
    else {
      decisionHandler(.cancel)
      return
    }
    decisionHandler(.allow)
  }

  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    reading?.cancel()
    loading = true
    error = nil
  }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    host = webView.url?.host() ?? ""
  }

  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) { report(error) }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    report(error)
  }

  private func report(_ failure: Error) {
    if (failure as? URLError)?.code == .cancelled { return }
    loading = false
    error = failure.localizedDescription
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    loading = false
    guard webView.url?.host() == "music.youtube.com" else { return }
    reading = Task { [weak self] in
      guard let self else { return }
      do {
        var confirmedLibrary = false
        for _ in 0..<25 {
          try Task.checkCancellation()
          guard webView.url?.host() == "music.youtube.com" else { return }
          let result = try await webView.callAsyncJavaScript(
            Self.libraryLinks, arguments: [:], in: nil, contentWorld: .defaultClient)
          try Task.checkCancellation()
          if let rows = result as? [[String: String]] {
            if webView.url?.path != "/library/playlists", let url = URL(string: Self.library) {
              webView.load(URLRequest(url: url))
              return
            }
            confirmedLibrary = true
            var seen = Set<String>()
            let links = rows.compactMap { row -> CollectionLink? in
              guard let id = row["id"], let name = row["title"], seen.insert(id).inserted else {
                return nil
              }
              return CollectionLink.playlist(id: id, title: name, image: row["image"])
            }
            if !links.isEmpty {
              self.completion?(links)
              return
            }
          }
          try await Task.sleep(for: .milliseconds(400))
        }
        if confirmedLibrary {
          self.completion?([])
          return
        }
        self.error = String(
          localized: "Could not confirm your library. Check your sign-in and refresh.")
      } catch {
        if !Task.isCancelled { self.report(error) }
      }
    }
  }

  private static let libraryLinks = """
    if (location.origin !== 'https://music.youtube.com') return null;
    const profile = document.querySelector('ytmusic-nav-bar ytmusic-settings-button img, ytmusic-nav-bar #avatar-btn img, ytmusic-nav-bar #avatar img');
    if (!profile || !profile.getClientRects().length) return null;
    if (location.pathname !== '/library/playlists') return [];
    const links = [];
    for (const a of document.querySelectorAll('ytmusic-browse-response a[href*="playlist?list="]')) {
      if (links.length >= 500) break;
      const url = new URL(a.href, location.href);
      const title = a.textContent.trim();
      if (url.origin !== location.origin || !title || !a.getClientRects().length) continue;
      const row = a.closest('ytmusic-two-row-item-renderer, ytmusic-responsive-list-item-renderer');
      links.push({id: url.searchParams.get('list'), title, image: row?.querySelector('img')?.src || ''});
    }
    return links;
    """
}
