import AVFoundation
import Foundation
import MediaPlayer
import Music
import Observation

public enum Loop: String, CaseIterable, Codable, Sendable {
  case off, queue, track
}

public enum Phase: Equatable, Sendable {
  case idle, signingIn, resolving, buffering, playing, paused, ended
  case failed(String)

  public var waiting: Bool { self == .resolving || self == .buffering }
}

@Observable @MainActor public final class Timeline {
  public fileprivate(set) var elapsed: Double = 0
  public fileprivate(set) var duration: Double = 0
}

@MainActor @Observable public final class Player {
  public let timeline = Timeline()
  public let library: Library
  public let client: MusicClient
  public private(set) var phase: Phase = .idle {
    didSet {
      guard phase != oldValue else { return }
      deadline?.cancel()
      if phase.waiting {
        deadline = Task { [weak self] in
          try? await Task.sleep(for: .seconds(28))
          guard !Task.isCancelled else { return }
          self?.fail(URLError(.timedOut))
        }
      }
    }
  }
  public private(set) var canSeek = false
  public private(set) var queue: [Track] = []
  public private(set) var index = 0
  public var loop: Loop = .off {
    didSet {
      refreshPreparation()
      updateNowPlaying()
    }
  }
  public var shuffle = false {
    didSet {
      resetShuffle()
      refreshPreparation()
      updateNowPlaying()
    }
  }
  private var unmutedVolume: Double = 1

  public func toggleMute() {
    if volume > 0 { unmutedVolume = volume }
    volume = volume == 0 ? unmutedVolume : 0
  }

  public var volume: Double = 1 {
    didSet {
      let level = min(1, max(0, volume))
      if let account { account.setVolume(level) } else { output.volume = Float(level) }
    }
  }
  public var current: Track? { queue.indices.contains(index) ? queue[index] : nil }
  public var active: Bool { phase == .playing || phase.waiting || phase == .signingIn }
  public var canAdvance: Bool {
    current != nil && (loop == .queue || (shuffle ? !remaining.isEmpty : index < queue.count - 1))
  }
  public var playOrder: [Int] {
    guard shuffle, current != nil else { return Array(queue.indices) }
    return previousIndices + [index] + remaining.reversed()
  }

  private let account: (any AccountPlayback)?
  @ObservationIgnored private lazy var output = AVPlayer()
  private var attached = false
  private let upcoming = UpcomingTrack()
  private var remaining: [Int] = []
  private var previousIndices: [Int] = []
  private var requested = false
  public private(set) var generation = UUID()
  @ObservationIgnored private var loader: MediaLoader?
  @ObservationIgnored private var lookup: Task<Void, Never>?
  @ObservationIgnored private var deadline: Task<Void, Never>?
  @ObservationIgnored private var seekID: UUID?
  @ObservationIgnored private var resumePosition: Double?
  @ObservationIgnored private var clock: Any?
  @ObservationIgnored private var observation: NSKeyValueObservation?
  @ObservationIgnored private var status: NSKeyValueObservation?
  @ObservationIgnored private var notifications: [NSObjectProtocol] = []
  @ObservationIgnored private var commands: [(MPRemoteCommand, Any)] = []

  public init(client: MusicClient, library: Library, account: (any AccountPlayback)? = nil) {
    self.client = client
    self.library = library
    self.account = account
    if let snapshot = library.lastPlayback() {
      restore(snapshot)
    }
    guard account == nil else { return }
    observation = output.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
      Task { @MainActor in self?.updatePlayback() }
    }
    clock = output.addPeriodicTimeObserver(
      forInterval: CMTime(value: 1, timescale: 2), queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.output.currentItem != nil, self.seekID == nil,
          self.resumePosition == nil
        else { return }
        let seconds = self.output.currentTime().seconds
        if seconds.isFinite {
          self.timeline.elapsed = max(seconds, 0)
          if self.phase == .playing { self.refreshPreparation() }
        }
      }
    }
  }

  private func restore(_ snapshot: PlaybackSnapshot) {
    queue = snapshot.queue
    index = snapshot.index
    loop = snapshot.loop
    volume = snapshot.volume
    shuffle = snapshot.shuffle
    if shuffle, let current = snapshot.order.firstIndex(of: index) {
      previousIndices = Array(snapshot.order.prefix(current))
      remaining = snapshot.order.dropFirst(current + 1).reversed()
    }
    timeline.duration = snapshot.duration
    timeline.elapsed = snapshot.elapsed
    canSeek = snapshot.duration > 0
    phase = .paused
  }

  public func play(_ tracks: [Track], at offset: Int = 0) {
    guard tracks.indices.contains(offset) else { return }
    queue = tracks
    index = offset
    resetShuffle()
    load()
  }

  public func select(_ offset: Int) {
    guard queue.indices.contains(offset) else { return }
    if shuffle, offset != index {
      previousIndices.removeAll { $0 == offset }
      previousIndices.append(index)
      remaining.removeAll { $0 == offset }
    }
    index = offset
    load()
  }

  public func activate(_ tracks: [Track], at offset: Int) {
    guard tracks.indices.contains(offset) else { return }
    if current?.id == tracks[offset].id {
      toggle()
    } else {
      play(tracks, at: offset)
    }
  }

  public func enqueue(_ track: Track, next: Bool = false) {
    if queue.isEmpty {
      play([track])
      return
    }
    let offset = next ? index + 1 : queue.count
    queue.insert(track, at: offset)
    if shuffle {
      previousIndices = previousIndices.map { $0 >= offset ? $0 + 1 : $0 }
      remaining = remaining.map { $0 >= offset ? $0 + 1 : $0 }
      if next { remaining.append(offset) } else { remaining.insert(offset, at: 0) }
    }
    refreshPreparation()
    updateNowPlaying()
  }

  public func remove(_ offset: Int) {
    guard queue.indices.contains(offset), offset != index else { return }
    queue.remove(at: offset)
    if offset < index { index -= 1 }
    func reindex(_ i: Int) -> Int? { i == offset ? nil : (i > offset ? i - 1 : i) }
    remaining = remaining.compactMap(reindex)
    previousIndices = previousIndices.compactMap(reindex)
    refreshPreparation()
    updateNowPlaying()
  }

  public enum Direction { case up, down }

  private func adjacent(to offset: Int, _ direction: Direction) -> (Int, Int)? {
    guard queue.indices.contains(offset) else { return nil }
    let step = direction == .up ? -1 : 1
    if shuffle {
      guard let source = remaining.firstIndex(of: offset),
        remaining.indices.contains(source - step)
      else { return nil }
      return (source, source - step)
    }
    guard queue.indices.contains(offset + step) else { return nil }
    return (offset, offset + step)
  }

  public func canMove(_ offset: Int, _ direction: Direction) -> Bool {
    adjacent(to: offset, direction) != nil
  }

  public func move(_ offset: Int, _ direction: Direction) {
    guard let (from, to) = adjacent(to: offset, direction) else { return }
    if shuffle {
      remaining.swapAt(from, to)
    } else {
      queue.swapAt(from, to)
      if index == from { index = to } else if index == to { index = from }
    }
    refreshPreparation()
    updateNowPlaying()
  }

  public func clearQueue() {
    requested = false
    detachItem()
    queue = []
    index = 0
    resetShuffle()
    timeline.elapsed = 0
    timeline.duration = 0
    library.savePlayback(nil)
    updateNowPlaying()
  }

  public func next() {
    if shuffle {
      if remaining.isEmpty && loop == .queue { resetShuffle() }
      if let offset = remaining.last { select(offset) } else if loop == .queue { select(index) }
    } else if index < queue.count - 1 {
      select(index + 1)
    } else if loop == .queue {
      select(0)
    }
  }

  public func previous() {
    if canSeek && timeline.elapsed > 3 {
      seek(to: 0)
    } else if shuffle, let last = previousIndices.popLast() {
      remaining.append(index)
      index = last
      load()
    } else if !shuffle && index > 0 {
      select(index - 1)
    } else {
      seek(to: 0)
    }
  }

  public func toggle() {
    guard current != nil else { return }
    switch phase {
    case .playing, .resolving, .buffering, .signingIn:
      requested = false
      upcoming.cancel()
      if let account {
        if attached { account.pause() } else { detachItem() }
      } else if output.currentItem == nil {
        detachItem()
      } else {
        output.pause()
      }
      phase = .paused
    case .paused:
      if let account, attached {
        requested = true
        phase = .buffering
        account.play()
      } else if account != nil || output.currentItem == nil {
        load(resuming: timeline.elapsed)
        return
      } else {
        requested = true
        phase = .buffering
        if resumePosition == nil { output.play() }
      }
    case .failed:
      load(resuming: timeline.elapsed)
    case .ended, .idle:
      load()
    }
    updateNowPlaying()
  }

  public func seek(to target: Double) {
    guard canSeek, target.isFinite, timeline.duration > 0 else { return }
    let seconds = min(max(target, 0), timeline.duration)
    if phase == .ended { phase = .paused }
    timeline.elapsed = seconds
    if let account {
      if attached { account.seek(to: seconds) }
      updateNowPlaying()
      return
    }
    if output.currentItem == nil {
      updateNowPlaying()
      return
    }
    refreshPreparation()
    let id = UUID()
    seekID = id
    output.seek(
      to: CMTime(seconds: seconds, preferredTimescale: 600),
      toleranceBefore: .zero, toleranceAfter: .zero
    ) { [weak self] _ in
      Task { @MainActor in
        guard let self, self.seekID == id else { return }
        self.seekID = nil
        self.updateNowPlaying()
      }
    }
    updateNowPlaying()
  }

  private func resetShuffle() {
    previousIndices = []
    remaining = shuffle ? queue.indices.filter { $0 != index }.shuffled() : []
  }

  private func refreshPreparation() {
    let offset = shuffle ? remaining.last : (index + 1 < queue.count ? index + 1 : 0)
    if let account {
      if phase == .playing || phase == .paused, attached, canAdvance,
        let offset, queue.indices.contains(offset), offset != index
      {
        account.prepare(queue[offset])
      } else {
        account.prepare(nil)
      }
      return
    }
    let left = timeline.duration - timeline.elapsed
    guard phase == .playing, timeline.duration > 0, left <= 16, loop != .track, canAdvance else {
      upcoming.cancel()
      return
    }
    guard let offset, queue.indices.contains(offset), offset != index else {
      upcoming.cancel()
      return
    }
    upcoming.prepare(queue[offset], using: client)
  }

  private func detachItem(keeping track: Track? = nil) {
    lookup?.cancel()
    lookup = nil
    phase = .idle
    seekID = nil
    resumePosition = nil
    canSeek = false
    generation = UUID()
    if let account {
      attached = false
      account.stop(keeping: track)
      return
    }
    status = nil
    for token in notifications { NotificationCenter.default.removeObserver(token) }
    notifications.removeAll()
    output.pause()
    output.replaceCurrentItem(with: nil)
    loader?.stop()
    loader = nil
    upcoming.cancel()
  }

  private func load(resuming position: Double = 0) {
    guard let current else { return }
    let prepared = upcoming.take(for: current)
    detachItem(keeping: current)
    resumePosition = position > 0 ? position : nil
    timeline.elapsed = position
    if position == 0 { timeline.duration = Double(current.duration ?? 0) }
    phase = .resolving
    requested = true
    updateNowPlaying()
    let revision = generation
    if let account {
      phase = .signingIn
      account.start(current, position: position, volume: volume) { [weak self] event in
        guard let self, self.generation == revision else { return }
        self.handle(event)
      }
      return
    }
    if let prepared {
      install(prepared, revision: revision)
      return
    }
    lookup = Task { [weak self, client] in
      do {
        let stream = try await client.stream(for: current)
        guard let self, self.generation == revision else { return }
        self.install(MediaLoader(stream: stream), revision: revision)
      } catch {
        guard let self, self.generation == revision else { return }
        self.fail(error)
      }
    }
  }

  public func disconnectAccount() {
    guard account != nil else { return }
    requested = false
    detachItem()
    if current != nil { phase = .paused }
    updateNowPlaying()
  }

  private func handle(_ event: AccountEvent) {
    switch event {
    case .connecting:
      phase = .resolving
    case .buffering:
      if requested { phase = .buffering }
    case .changed(let track):
      guard track.id != current?.id else { return }
      enqueue(track, next: true)
      if shuffle {
        previousIndices.append(index)
        remaining.removeAll { $0 == index + 1 }
      }
      index += 1
      timeline.elapsed = 0
      timeline.duration = 0
      canSeek = false
      if phase == .playing { library.heard(track) }
      refreshPreparation()
    case .playing:
      attached = true
      requested = true
      phase = .playing
      if let current { library.heard(current) }
      refreshPreparation()
    case .paused:
      attached = true
      requested = false
      phase = .paused
    case .position(let seconds, let duration, let seekable):
      guard (0...Double(Int32.max)).contains(duration), (0...duration).contains(seconds) else {
        return
      }
      timeline.elapsed = seconds
      timeline.duration = duration
      guard canSeek != seekable else { return }
      canSeek = seekable
    case .ended:
      if loop == .track {
        load()
      } else if canAdvance {
        next()
      } else {
        requested = false
        detachItem()
        phase = .ended
      }
    case .cancelled:
      disconnectAccount()
    case .failed(let error):
      fail(error)
    }
    updateNowPlaying()
  }

  private func install(_ loader: MediaLoader, revision: UUID) {
    if let seconds = loader.duration, seconds > 0 { timeline.duration = Double(seconds) }
    self.loader = loader
    phase = .buffering
    let item = loader.item()
    observe(item, revision: revision)
    output.replaceCurrentItem(with: item)
    if requested && resumePosition == nil { output.play() }
  }

  private func observe(_ item: AVPlayerItem, revision: UUID) {
    status = item.observe(\.status, options: [.new]) { [weak self] _, _ in
      Task { @MainActor in
        guard let self, self.generation == revision else { return }
        self.updatePlayback()
      }
    }
    for name in [
      AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification,
    ] {
      let token = NotificationCenter.default.addObserver(forName: name, object: item, queue: .main)
      {
        [weak self] _ in
        MainActor.assumeIsolated {
          guard let self, self.generation == revision else { return }
          if name == AVPlayerItem.didPlayToEndTimeNotification {
            self.finish()
          } else {
            self.fail(self.output.currentItem?.error)
          }
        }
      }
      notifications.append(token)
    }
  }

  private func updatePlayback() {
    guard let item = output.currentItem, let current else { return }
    if item.status == .failed {
      fail(item.error)
      return
    }
    if item.duration.seconds.isFinite, item.duration.seconds > 0 {
      timeline.duration = item.duration.seconds
    }
    canSeek = item.status == .readyToPlay && timeline.duration > 0
    if let position = resumePosition, item.status == .readyToPlay {
      resumePosition = nil
      if canSeek, position < timeline.duration { seek(to: position) }
      if requested { output.play() }
    }
    guard requested else { return }
    if output.timeControlStatus == .playing {
      phase = .playing
      library.heard(current)
    } else {
      phase = .buffering
    }
    updateNowPlaying()
  }

  private func finish() {
    if loop == .track {
      seek(to: 0)
      output.play()
    } else if canAdvance {
      next()
    } else {
      requested = false
      upcoming.cancel()
      phase = .ended
      updateNowPlaying()
    }
  }

  private func fail(_ error: Error?) {
    requested = false
    let resolving = phase == .resolving
    detachItem()
    if (error as? URLError)?.code == .timedOut {
      phase = .failed(
        resolving
          ? String(localized: "The track request timed out. Try again.")
          : String(localized: "Audio buffering timed out. Retry or choose another track."))
    } else {
      phase = .failed(error?.localizedDescription ?? MusicError.noStream.localizedDescription)
    }
    updateNowPlaying()
  }

  public func enableMediaKeys() {
    guard commands.isEmpty else { return }
    let remote = MPRemoteCommandCenter.shared()
    func bind(_ command: MPRemoteCommand, _ action: @escaping @MainActor @Sendable (Player) -> Void)
    {
      command.isEnabled = true
      let token = command.addTarget { [weak self] _ in
        Task { @MainActor in if let self { action(self) } }
        return .success
      }
      commands.append((command, token))
    }
    bind(remote.playCommand) { if !$0.active { $0.toggle() } }
    bind(remote.pauseCommand) { if $0.active { $0.toggle() } }
    bind(remote.togglePlayPauseCommand) { $0.toggle() }
    bind(remote.previousTrackCommand) { $0.previous() }
    bind(remote.nextTrackCommand) { $0.next() }
    let seek = remote.changePlaybackPositionCommand
    seek.isEnabled = true
    let token = seek.addTarget { [weak self] event in
      guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
        return .commandFailed
      }
      Task { @MainActor in self?.seek(to: position) }
      return .success
    }
    commands.append((seek, token))
    updateNowPlaying()
  }

  private func updateNowPlaying() {
    guard !commands.isEmpty else { return }
    let remote = MPRemoteCommandCenter.shared()
    remote.nextTrackCommand.isEnabled = canAdvance
    remote.changePlaybackPositionCommand.isEnabled = canSeek
    let center = MPNowPlayingInfoCenter.default()
    guard let current else {
      center.nowPlayingInfo = nil
      center.playbackState = .stopped
      return
    }
    center.nowPlayingInfo = [
      MPMediaItemPropertyTitle: current.title,
      MPMediaItemPropertyArtist: current.artist,
      MPMediaItemPropertyPlaybackDuration: timeline.duration,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: timeline.elapsed,
      MPNowPlayingInfoPropertyPlaybackRate: phase == .playing ? 1.0 : 0.0,
    ]
    center.playbackState = phase == .playing ? .playing : .paused
  }

  public func shutdown() {
    if current != nil { library.savePlayback(PlaybackSnapshot(self)) }
    detachItem()
    if let clock { output.removeTimeObserver(clock) }
    clock = nil
    observation = nil
    releaseMediaKeys()
  }

  public func releaseMediaKeys() {
    if !commands.isEmpty { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
    for (command, target) in commands { command.removeTarget(target) }
    commands.removeAll()
  }
}
