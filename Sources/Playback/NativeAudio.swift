import AVFoundation
import Music

// Concurrent first-use of AVAudioPlayer can race in the system file-type
// cache. Serialize decoder setup without blocking controls or the UI.
actor AudioDecoder {
  static let shared = AudioDecoder()
  private init() {}

  func prime(_ data: Data, duration: Int?) -> sending AVAudioPlayer? {
    guard !Task.isCancelled, data.count <= TrackBuffer.limit,
      let player = try? AVAudioPlayer(data: data, fileTypeHint: AVFileType.m4a.rawValue),
      player.duration.isFinite, player.duration > 0, player.duration < Double(Int32.max),
      player.numberOfChannels > 0
    else { return nil }
    if let duration, duration > 0, abs(Double(duration) - player.duration) > 3 { return nil }
    player.volume = 0
    guard !Task.isCancelled, player.prepareToPlay() else { return nil }
    return player
  }
}

@MainActor final class NativeAudio: NSObject, AVAudioPlayerDelegate {
  private struct Update: Sendable {
    var play: Bool?
    var seek: Double?
    var volume: Float?
  }

  let track: Track
  private let commands: AsyncStream<Void>.Continuation
  private var pending = Update()
  private var level: Float = 0
  private var worker: Task<Void, Never>?
  private var clock: Task<Void, Never>?
  private var send: ((PlaybackEvent) -> Void)?
  private var requested = false

  init(_ track: Track, player: sending AVAudioPlayer) {
    self.track = track
    // Keep one wake-up and the last value of each control. A drag must
    // never queue hundreds of obsolete seeks behind device startup.
    let (stream, commands) = AsyncStream.makeStream(
      of: Void.self, bufferingPolicy: .bufferingNewest(1))
    self.commands = commands
    super.init()
    worker = Task.detached(priority: .userInitiated) { [weak self] in
      player.delegate = self
      defer {
        player.delegate = nil
        player.stop()
      }
      for await _ in stream {
        guard !Task.isCancelled, let change = await self?.takeUpdate() else { break }
        if change.play == false { player.pause() }
        if let time = change.seek { player.currentTime = min(player.duration, max(0, time)) }
        if change.play == true {
          // Opening the device may block. A superseded start stays silent.
          player.volume = 0
          guard player.play() else {
            await self?.failed()
            return
          }
          guard !Task.isCancelled else { return }
          if let level = await self?.startVolume {
            player.volume = level
            await self?.started()
          }
        } else if let level = change.volume {
          player.volume = level
        }
        await self?.sample(player.currentTime, duration: player.duration)
      }
    }
  }

  deinit {
    worker?.cancel()
    commands.finish()
    clock?.cancel()
  }

  private func takeUpdate() -> Update {
    defer { pending = Update() }
    return pending
  }

  private var startVolume: Float? { requested ? level : nil }

  func start(at offset: Double, volume: Double, notify: @escaping (PlaybackEvent) -> Void) {
    send = notify
    level = Float(min(1, max(0, volume)))
    if offset > 0 { pending.seek = offset }
    play()
  }

  func play() {
    requested = true
    send?(.buffering(fraction: nil))
    pending.play = true
    commands.yield()
  }

  private func started() {
    guard requested else { return }
    send?(.playing)
    clock?.cancel()
    clock = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled, let self else { return }
        commands.yield()
      }
    }
  }

  func pause() {
    requested = false
    clock?.cancel()
    pending.play = false
    commands.yield()
    send?(.paused)
  }

  func seek(to seconds: Double) {
    guard seconds.isFinite else { return }
    pending.seek = seconds
    commands.yield()
  }

  func setVolume(_ value: Double) {
    level = Float(min(1, max(0, value)))
    pending.volume = level
    commands.yield()
  }

  private func sample(_ seconds: Double, duration: Double) {
    guard pending.seek == nil else { return }
    send?(.position(seconds: seconds, duration: duration, seekable: true))
  }

  private func failed() { send?(.failed(URLError(.cannotDecodeContentData))) }

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    Task { @MainActor [weak self] in
      guard let self, requested else { return }
      clock?.cancel()
      if flag { send?(.ended) } else { failed() }
    }
  }

  nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
    Task { @MainActor [weak self] in self?.failed() }
  }

  func rewind() {
    send = nil
    pause()
    seek(to: 0)
  }

  func stop() {
    requested = false
    clock?.cancel()
    send = nil
    worker?.cancel()
    commands.finish()
  }
}
