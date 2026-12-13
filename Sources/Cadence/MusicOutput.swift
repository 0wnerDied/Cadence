import Music
import Playback
import WebKit

@MainActor @Observable final class MusicOutput: NSObject, PlaybackOutput, WKScriptMessageHandler {
  let account: Account
  private(set) var page: MusicPage?
  enum Notice { case sponsored, needsAction }
  private(set) var notice: Notice?
  var showingSite = false
  @ObservationIgnored private var task: Task<Void, Never>?
  @ObservationIgnored private var receive: (@MainActor (PlaybackEvent) -> Void)?
  @ObservationIgnored private var volume: Double = 1
  @ObservationIgnored private var listening = false
  @ObservationIgnored private var upcoming: (id: String, page: MusicPage)?

  init(account: Account) {
    self.account = account
  }

  func prepare(_ track: Track?) {
    guard upcoming?.id != track?.id else { return }
    upcoming?.page.close()
    upcoming = nil
    guard account.connected || account.refreshing, let track, let url = track.shareURL else {
      return
    }
    let next = MusicPage(url: url, store: account.store, forPlayback: true)
    upcoming = (track.id, next)
    next.openSuspended()
  }

  private func takePage(for id: String, url: URL) -> MusicPage {
    defer { upcoming = nil }
    if let upcoming, upcoming.id == id,
      upcoming.page.state == .loading || upcoming.page.state == .ready
    {
      return upcoming.page
    }
    upcoming?.page.close()
    let page = MusicPage(url: url, store: account.store, forPlayback: true)
    page.openSuspended()
    return page
  }

  func start(
    _ track: Track, position: Double, volume: Double,
    notify: @escaping @MainActor (PlaybackEvent) -> Void
  ) {
    self.volume = volume
    receive = notify
    // Overlap the selected page with restoration. Media stays suspended
    // until both the account and the exact player document are ready.
    if !account.connected && account.refreshing { prepare(track) }
    account.requireSignIn { [weak self] result in
      guard let self else { return }
      switch result {
      case .failure(let error):
        prepare(nil)
        notify(error is CancellationError ? .cancelled : .failed(error))
      case .success(let purpose):
        if purpose == .signIn { prepare(nil) }
        guard let url = track.shareURL else { return notify(.failed(MusicError.invalidResponse)) }
        notify(.connecting)
        let page = takePage(for: track.id, url: url)
        self.page = page
        page.view.configuration.userContentController.add(
          self, contentWorld: .defaultClient, name: "cadencePlayback")
        page.onState = { [weak self, weak page] state in
          guard let self, let page, self.page === page else { return }
          switch state {
          case .loading: break
          case .ready:
            listening = false
            task?.cancel()
            task = Task { [weak self] in
              await self?.connect(page, id: track.id, position: position)
            }
          case .failed: notify(.failed(LoginFailure.unavailable))
          case .signIn: expire()
          }
        }
        if page.state == .ready { page.onState?(.ready) }
      }
    }
  }

  private func expire() {
    account.sessionExpired()
    receive?(.failed(LoginFailure.signedOut))
  }

  private func connect(_ page: MusicPage, id: String, position: Double) async {
    let view = page.view
    do {
      var guest = false
      for _ in 0..<100 {
        try Task.checkCancellation()
        let status = try await view.callAsyncJavaScript(
          MusicControls.readiness, arguments: ["id": id], in: nil, contentWorld: .defaultClient)
        try Task.checkCancellation()
        if status as? String == "ready" {
          receive?(.buffering)
          // Apply the latest slider value while the preloaded page is silent.
          var level: Double
          repeat {
            level = volume
            _ = try await view.callAsyncJavaScript(
              MusicControls.bindVolume, arguments: ["level": level], in: nil,
              contentWorld: .defaultClient)
            try Task.checkCancellation()
          } while level != volume
          listening = true
          await view.setAllMediaPlaybackSuspended(false)
          try Task.checkCancellation()
          _ = try await view.callAsyncJavaScript(
            MusicControls.attach, arguments: ["position": position, "id": id],
            in: nil, contentWorld: .defaultClient)
          return
        }
        if status as? String == "guest" {
          if guest { return expire() }
          guest = true
        } else {
          guest = false
        }
        try await Task.sleep(for: .milliseconds(250))
      }
      receive?(.failed(LoginFailure.unconfirmed))
    } catch {
      if !Task.isCancelled { receive?(.failed(LoginFailure.unavailable)) }
    }
  }

  func userContentController(
    _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    guard listening, let page, message.webView === page.view, message.frameInfo.isMainFrame,
      message.frameInfo.securityOrigin.protocol == "https",
      message.frameInfo.securityOrigin.host == "music.youtube.com",
      let data = message.body as? [String: Any], let event = data["event"] as? String
    else { return }
    switch event {
    case "playing":
      if notice == .needsAction { notice = nil }
      receive?(.playing)
    case "changed":
      guard let id = data["id"] as? String, let title = data["title"] as? String,
        let track = Track.fromMusicPage(
          id: id, title: title, artist: data["artist"] as? String ?? "",
          image: data["image"] as? String)
      else { return }
      receive?(.changed(track))
    case "sponsored": notice = .sponsored
    case "pause": receive?(.paused)
    case "waiting": receive?(.buffering)
    case "ended": receive?(.ended)
    case "prompt":
      notice = .needsAction
      receive?(.paused)
    case "time":
      guard let elapsed = data["elapsed"] as? Double, let duration = data["duration"] as? Double
      else { return }
      if notice == .sponsored { notice = nil }
      receive?(
        .position(seconds: elapsed, duration: duration, seekable: data["seekable"] as? Bool == true)
      )
    default: break
    }
  }

  func play() { send("play") }
  func pause() { send("pause") }
  func seek(to seconds: Double) { send("seek", value: seconds) }
  func setVolume(_ volume: Double) {
    self.volume = volume
    send("volume", value: volume)
  }

  private func send(_ command: String, value: Double = 0) {
    guard let page, listening else { return }
    Task { [weak self, weak page] in
      guard let self, let page, self.page === page else { return }
      guard listening, command != "volume" || volume == value else { return }
      do {
        _ = try await page.view.callAsyncJavaScript(
          MusicControls.command, arguments: ["command": command, "value": value],
          in: nil, contentWorld: .defaultClient)
      } catch {
        guard self.page === page else { return }
        notice = .needsAction
        receive?(.paused)
      }
    }
  }

  func stop(keeping track: Track?) {
    if upcoming?.id != track?.id { prepare(nil) }
    account.cancelPendingPlayback()
    task?.cancel()
    task = nil
    receive = nil
    listening = false
    page?.view.configuration.userContentController.removeScriptMessageHandler(
      forName: "cadencePlayback", contentWorld: .defaultClient)
    page?.close()
    page = nil
    showingSite = false
    notice = nil
  }
}
