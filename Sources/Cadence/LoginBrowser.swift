import Observation
import WebKit

enum LoginFailure: LocalizedError {
  case signedOut
  case unconfirmed
  case unavailable

  var errorDescription: String? {
    switch self {
    case .signedOut: String(localized: "YouTube Music is signed out. Please sign in again.")
    case .unconfirmed:
      String(localized: "Could not confirm your library. Check your sign-in and refresh.")
    case .unavailable: String(localized: "Could not load YouTube Music. Try again.")
    }
  }
}

@Observable @MainActor final class LoginBrowser: NSObject, WKNavigationDelegate, Identifiable {
  enum Purpose { case signIn, restore }
  private enum Phase { case checking, google, confirming }

  let view: WKWebView
  let purpose: Purpose
  private(set) var host = LoginBrowser.musicHost
  private(set) var loading = true
  private var phase = Phase.checking
  var showingForm: Bool { phase == .google && host != Self.musicHost }

  private static let musicHost = "music.youtube.com"
  private static let library = "https://\(musicHost)/library/playlists"
  @ObservationIgnored private var musicAgent: String?
  @ObservationIgnored private var work: Task<Void, Never>?
  @ObservationIgnored private var completion: ((Result<LibrarySnapshot, LoginFailure>) -> Void)?

  init(_ purpose: Purpose, store: WKWebsiteDataStore) {
    self.purpose = purpose
    let config = WKWebViewConfiguration()
    config.websiteDataStore = store
    view = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
    super.init()
  }

  func start(_ completion: @escaping (Result<LibrarySnapshot, LoginFailure>) -> Void) {
    self.completion = completion
    view.navigationDelegate = self
    work = Task { [weak self] in
      guard let self else { return }
      // Read the engine version on the initial blank document, before any navigation.
      let agent = try? await view.callAsyncJavaScript(
        "return navigator.userAgent;", arguments: [:], in: nil, contentWorld: .defaultClient)
      guard !Task.isCancelled else { return }
      guard let native = agent as? String,
        let webKit = native.split(separator: " ").first(where: { $0.hasPrefix("AppleWebKit/") })
      else {
        finish(.failure(.unavailable))
        return
      }
      // Music needs WebKit's Safari compatibility token to render its library.
      let version = webKit.dropFirst("AppleWebKit/".count)
      musicAgent = "\(native) Safari/\(version) Cadence"
      loadLibrary()
    }
  }

  private func loadLibrary() {
    guard let url = URL(string: Self.library) else {
      finish(.failure(.unavailable))
      return
    }
    view.customUserAgent = musicAgent
    view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
  }

  private func signedOut() {
    guard purpose == .signIn, phase == .checking else {
      finish(.failure(.signedOut))
      return
    }
    var login = URLComponents(string: "https://accounts.google.com/ServiceLogin")
    login?.queryItems = [
      URLQueryItem(name: "service", value: "youtube"),
      URLQueryItem(name: "continue", value: Self.library),
    ]
    guard let url = login?.url else {
      finish(.failure(.unavailable))
      return
    }
    phase = .google
    // Let WebKit handle Google sign-in with its unmodified browser identity.
    view.customUserAgent = nil
    view.load(URLRequest(url: url))
  }

  func stop() {
    work?.cancel()
    work = nil
    completion = nil
    view.navigationDelegate = nil
    view.stopLoading()
  }

  private func finish(_ result: Result<LibrarySnapshot, LoginFailure>) {
    let callback = completion
    stop()
    callback?(result)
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
      url.user == nil, url.password == nil, url.port == nil || url.port == 443,
      ["google.com", "youtube.com"].contains(where: { name == $0 || name.hasSuffix("." + $0) })
    else {
      decisionHandler(.cancel)
      return
    }
    if phase != .google && name != Self.musicHost {
      decisionHandler(.cancel)
      signedOut()
      return
    }
    decisionHandler(.allow)
  }

  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    work?.cancel()
    loading = true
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

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    finish(.failure(.unavailable))
  }

  private func report(_ error: Error) {
    guard (error as? URLError)?.code != .cancelled else { return }
    finish(.failure(.unavailable))
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    loading = false
    guard webView.url?.host() == Self.musicHost else {
      if phase != .google { signedOut() }
      return
    }
    if phase == .google {
      phase = .confirming
      loadLibrary()
      return
    }
    work = Task { [weak self] in await self?.readLibrary() }
  }

  private func readLibrary() async {
    var verified: LibrarySnapshot?
    var guest = false
    do {
      for _ in 0..<30 {
        try Task.checkCancellation()
        guard view.url?.host() == Self.musicHost else { return }
        let result = try await view.callAsyncJavaScript(
          LibrarySnapshot.read, arguments: [:], in: nil, contentWorld: .defaultClient)
        try Task.checkCancellation()
        if let page = result as? [String: Any] {
          let signedOut = page["signedOut"] as? Bool == true
          if signedOut && guest {
            self.signedOut()
            return
          }
          guest = signedOut
          if let snapshot = LibrarySnapshot(page) {
            if !snapshot.playlists.isEmpty || page["empty"] as? Bool == true {
              finish(.success(snapshot))
              return
            }
            verified = snapshot
          }
        }
        try await Task.sleep(for: .milliseconds(350))
      }
      if let verified { finish(.success(verified)) } else { finish(.failure(.unconfirmed)) }
    } catch {
      if !Task.isCancelled { finish(.failure(.unconfirmed)) }
    }
  }
}
