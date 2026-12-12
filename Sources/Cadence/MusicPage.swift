import SwiftUI
import WebKit

extension WKWebView {
  private static var musicAgent: String?

  // Read WebKit's own version on the blank document before navigating to Music.
  func musicUserAgent() async -> String? {
    if let agent = Self.musicAgent { return agent }
    let agent = try? await callAsyncJavaScript(
      "return navigator.userAgent;", arguments: [:], in: nil, contentWorld: .defaultClient)
    guard let native = agent as? String,
      let webKit = native.split(separator: " ").first(where: { $0.hasPrefix("AppleWebKit/") })
    else { return nil }
    let version = webKit.dropFirst("AppleWebKit/".count)
    let value = "\(native) Safari/\(version) Cadence"
    Self.musicAgent = value
    return value
  }
}

@MainActor @Observable final class MusicPage: NSObject, Identifiable, WKNavigationDelegate {
  enum State { case loading, ready, failed, signIn }

  let view: WKWebView
  private let url: URL
  private var readyOnCommit: Bool
  @ObservationIgnored private var opening: Task<Void, Never>?
  @ObservationIgnored var onState: ((State) -> Void)?
  private(set) var state = State.loading {
    didSet { onState?(state) }
  }

  init(url: URL, store: WKWebsiteDataStore, forPlayback: Bool = false) {
    self.url = url
    readyOnCommit = forPlayback
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = store
    if forPlayback { configuration.mediaTypesRequiringUserActionForPlayback = [] }
    view = WKWebView(
      frame: NSRect(x: 0, y: 0, width: 960, height: 600), configuration: configuration)
    super.init()
    view.navigationDelegate = self
  }

  func openSuspended(readWhenCommitted: Bool = false) {
    readyOnCommit = readyOnCommit || readWhenCommitted
    opening = Task { [weak self] in
      guard let self else { return }
      await view.setAllMediaPlaybackSuspended(true)
      if !Task.isCancelled { await open() }
    }
  }

  func open() async {
    let agent = await view.musicUserAgent()
    guard !Task.isCancelled else { return }
    guard let agent else {
      state = .failed
      return
    }
    view.customUserAgent = agent
    reload()
  }

  func reload() {
    state = .loading
    view.load(URLRequest(url: url, timeoutInterval: 25))
  }

  func read(_ script: String, arguments: [String: Any]) async throws -> [String: Any] {
    let deadline = ContinuousClock.now.advanced(by: .seconds(35))
    var guest = false
    while ContinuousClock.now < deadline {
      try Task.checkCancellation()
      switch state {
      case .failed: throw LoginFailure.unavailable
      case .signIn: throw LoginFailure.signedOut
      case .loading: break
      case .ready:
        let response = try await view.callAsyncJavaScript(
          script, arguments: arguments, in: nil, contentWorld: .defaultClient)
        try Task.checkCancellation()
        if let data = response as? [String: Any] {
          if data["signedOut"] as? Bool != true { return data }
          if guest { throw LoginFailure.signedOut }
          guest = true
        } else {
          guest = false
        }
      }
      try await Task.sleep(for: .milliseconds(200))
    }
    throw URLError(.timedOut)
  }

  func close() {
    onState = nil
    opening?.cancel()
    opening = nil
    view.navigationDelegate = nil
    view.stopLoading()
    view.setAllMediaPlaybackSuspended(true, completionHandler: nil)
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
  ) {
    guard action.targetFrame?.isMainFrame != false else {
      decisionHandler(.allow)
      return
    }
    guard let target = action.request.url, target.scheme == "https",
      target.host() == "music.youtube.com", target.user == nil, target.password == nil,
      target.port == nil || target.port == 443
    else {
      decisionHandler(.cancel)
      if action.request.url?.host() == "accounts.google.com" { state = .signIn }
      return
    }
    decisionHandler(.allow)
  }

  // Readers with their own readiness checks can start before images finish loading.
  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    if readyOnCommit { state = .ready }
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    if state == .loading { state = .ready }
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    report(error)
  }

  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) { report(error) }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { state = .failed }

  private func report(_ error: Error) {
    if state != .signIn && (error as? URLError)?.code != .cancelled { state = .failed }
  }
}

struct MusicSheet: View {
  @Environment(\.dismiss) private var dismiss
  let page: MusicPage

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Label("music.youtube.com", systemImage: "lock.fill").font(.callout.weight(.medium))
        Spacer()
        if page.state == .loading { ProgressView().controlSize(.small) }
        Button("Refresh", systemImage: "arrow.clockwise") { page.reload() }
          .iconButton().help("Refresh")
        Button("Close") { dismiss() }.actionButton().keyboardShortcut(.cancelAction)
      }.padding(12)
      Divider()
      if page.state == .signIn || page.state == .failed {
        ContentUnavailableView {
          Label("YouTube Music", systemImage: "play.rectangle")
        } description: {
          Text(
            page.state == .signIn
              ? "Use the account tab to sign in, then reopen this page."
              : "Could not load YouTube Music. Try again.")
        } actions: {
          if page.state == .failed { Button("Retry") { page.reload() }.actionButton() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        MusicSite(view: page.view)
      }
    }
    .frame(minWidth: 780, idealWidth: 960, minHeight: 510, idealHeight: 640)
    .task { await page.open() }
    .onDisappear { page.close() }
  }
}

struct MusicSite: NSViewRepresentable {
  let view: WKWebView
  func makeNSView(context: Context) -> WKWebView { view }
  func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct MusicSiteOverlay: View {
  @Environment(Workspace.self) private var workspace
  @Environment(\.palette) private var palette
  let page: MusicPage

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Label("music.youtube.com", systemImage: "lock.fill").foregroundStyle(.secondary)
        Spacer()
        if workspace.playback.showingSite {
          Button("Close") { workspace.playback.showingSite = false }
            .actionButton().keyboardShortcut(.cancelAction)
        }
      }
      .frame(height: 54)
      .padding(.leading, 94).padding(.trailing, 22)
      MusicSite(view: page.view)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding([.horizontal, .bottom], 12)
    }
    .background(palette.base)
  }
}
