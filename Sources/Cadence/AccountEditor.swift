import Music
import WebKit

struct PlaylistChoices: Identifiable {
  let id = UUID()
  let track: Track
  let titles: [String]
}

/// A single user-initiated action owns the page until the site confirms it.
@MainActor @Observable final class AccountEditor {
  private(set) var page: MusicPage?
  private(set) var busy = false
  private(set) var choices: PlaylistChoices?
  var error: String?
  var success: String?
  @ObservationIgnored private var task: Task<Void, Never>?
  @ObservationIgnored private var banner: Task<Void, Never>?
  @ObservationIgnored private var selection: CheckedContinuation<String, Error>?

  func select(_ title: String?) {
    guard let selection else { return }
    self.selection = nil
    choices = nil
    if let title {
      selection.resume(returning: title)
    } else {
      selection.resume(throwing: CancellationError())
    }
  }

  func reset() {
    task?.cancel()
    task = nil
    select(nil)
    banner?.cancel()
    page?.close()
    page = nil
    busy = false
    error = nil
    success = nil
  }

  func perform(_ action: AccountCommand, in workspace: Workspace) {
    let account = workspace.account
    guard !busy, account.connected, !account.signingOut else { return }
    busy = true
    error = nil
    success = nil
    banner?.cancel()
    task = Task { [weak self, weak workspace] in
      guard let self, let workspace else { return }
      defer {
        if !Task.isCancelled {
          page?.close()
          page = nil
          task = nil
          busy = false
        }
      }
      do {
        try await execute(action, account: account)
        try Task.checkCancellation()
        account.profile?.clearPreviews()
        switch action {
        case .rate:
          if workspace.route == .section(.favorites) { workspace.refresh() }
        case .create, .rename, .delete:
          if case .delete(let list) = action {
            let removed: (Route) -> Bool = { $0.playlist?.browse == list.browse }
            if removed(workspace.route) { workspace.select(.account) }
            workspace.path.removeAll(where: removed)
            workspace.ahead.removeAll(where: removed)
          }
          account.refresh()
        case .add, .remove:
          if case .accountPlaylist = workspace.route { workspace.refresh() }
        }
        success = String(localized: "Updated in YouTube Music")
        banner = Task { [weak self] in
          try? await Task.sleep(for: .seconds(3))
          if !Task.isCancelled { self?.success = nil }
        }
      } catch is CancellationError {
        return
      } catch {
        guard !Task.isCancelled else { return }
        if case LoginFailure.signedOut = error { account.sessionExpired() }
        self.error = error.localizedDescription
      }
    }
  }

  private func execute(_ action: AccountCommand, account: Account) async throws {
    try Task.checkCancellation()
    guard let url = action.destination else { throw MusicError.invalidResponse }
    let site = MusicPage(url: url, store: account.store)
    page = site
    site.openSuspended()
    var command = action.arguments
    for step in action.steps {
      let response = try await run(step, command: command, url: url, on: site, account: account)
      if step == .options, case .add(let track) = action {
        guard let names = response as? [String], !names.isEmpty, names.count <= 500,
          names.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 2048 })
        else { throw AccountEditError.noPlaylists }
        command["title"] = try await withCheckedThrowingContinuation { choice in
          selection = choice
          choices = PlaylistChoices(track: track, titles: names)
        }
      }
    }
    // A pressed button can be optimistic. Confirm the rating in a new
    // read-only document while the original page finishes the change.
    if case .rate = action {
      let check = MusicPage(url: url, store: account.store)
      defer { check.close() }
      check.openSuspended()
      _ = try await run(.verify, command: command, url: url, on: check, account: account)
    }
  }

  private func run(
    _ step: AccountStep, command: [String: String], url: URL, on site: MusicPage,
    account: Account
  ) async throws -> Any? {
    let deadline = ContinuousClock.now.advanced(by: .seconds(step == .ready ? 35 : 15))
    while true {
      try Task.checkCancellation()
      guard account.connected, !account.signingOut, site.state != .signIn else {
        throw LoginFailure.signedOut
      }
      guard site.state != .failed else { throw LoginFailure.unavailable }
      if site.state == .ready {
        let status = try await site.view.callAsyncJavaScript(
          AccountControls.script,
          arguments: ["command": command, "step": step.rawValue, "target": url.absoluteString],
          in: nil, contentWorld: .defaultClient)
        try Task.checkCancellation()
        if step == .options, status is [String] { return status }
        if let result = status as? String {
          if result == "done" { return nil }
          if result == "signedOut" { throw LoginFailure.signedOut }
          if let failure = AccountEditError(rawValue: result) { throw failure }
          throw AccountEditError.unavailable
        }
      }
      guard ContinuousClock.now < deadline else {
        if step == .options { throw AccountEditError.noPlaylists }
        throw step == .verify ? AccountEditError.unconfirmed : AccountEditError.unavailable
      }
      try await Task.sleep(for: .milliseconds(220))
    }
  }
}
