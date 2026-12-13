import Foundation
import MediaPlayer
import Music
import Observation

public enum Loop: String, CaseIterable, Codable, Sendable {
  case off, queue, track
}

public enum Phase: Equatable, Sendable {
  case idle, selecting, signingIn, resolving, buffering, playing, paused, ended
  case failed(String)

  public var waiting: Bool { self == .resolving || self == .buffering }
}

@Observable @MainActor public final class Timeline {
  public private(set) var sampledAt = Date.now
  public fileprivate(set) var elapsed: Double = 0 {
    didSet { sampledAt = .now }
  }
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
  public private(set) var playOrder: [Int] = []
  private var cursor = 0
  public var index: Int { playOrder.indices.contains(cursor) ? playOrder[cursor] : 0 }
  public var loop: Loop = .off {
    didSet {
      refreshPreparation()
      updateNowPlaying()
    }
  }
  public var shuffle = false {
    didSet {
      guard oldValue != shuffle else { return }
      resetOrder(startingAt: index)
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
      output.setVolume(level)
    }
  }
  public var current: Track? { queue.indices.contains(index) ? queue[index] : nil }
  public var active: Bool {
    phase == .playing || phase.waiting || phase == .signingIn || phase == .selecting
  }
  public var canAdvance: Bool {
    !playOrder.isEmpty && (loop == .queue || cursor + 1 < playOrder.count)
  }

  private let output: any PlaybackOutput
  private var attached = false
  @ObservationIgnored private var shuffledRestart: Int?
  @ObservationIgnored public var preloadingSuspended = false {
    didSet {
      if oldValue != preloadingSuspended { refreshPreparation() }
    }
  }
  private var requested = false
  // A ranking request may span a track change, but never a replacement queue.
  public private(set) var queueID = UUID()
  public private(set) var generation = UUID()
  @ObservationIgnored private var selection: Task<Void, Never>?
  @ObservationIgnored private var deadline: Task<Void, Never>?
  @ObservationIgnored private var commands: [(MPRemoteCommand, Any)] = []

  public init(client: MusicClient, library: Library, output: any PlaybackOutput) {
    self.client = client
    self.library = library
    self.output = output
    if let snapshot = library.lastPlayback() {
      restore(snapshot)
    }
  }

  private func restore(_ snapshot: PlaybackSnapshot) {
    shuffle = snapshot.shuffle
    loop = snapshot.loop
    volume = snapshot.volume
    queue = snapshot.queue
    playOrder = snapshot.order
    cursor = snapshot.order.firstIndex(of: snapshot.index) ?? 0
    timeline.duration = snapshot.duration
    timeline.elapsed = snapshot.elapsed
    canSeek = snapshot.duration > 0
    phase = .paused
  }

  public func play(_ tracks: [Track], at offset: Int = 0) {
    guard tracks.indices.contains(offset) else { return }
    queueID = UUID()
    queue = tracks
    resetOrder(startingAt: offset)
    load()
  }

  public func select(_ offset: Int) {
    guard queue.indices.contains(offset) else { return }
    if !shuffle {
      cursor = offset
    } else if offset != index, let selected = playOrder.firstIndex(of: offset) {
      if selected <= cursor { cursor -= 1 }
      playOrder.remove(at: selected)
      cursor += 1
      playOrder.insert(offset, at: cursor)
    }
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

  public enum QueuePosition: Sendable { case next, end }

  public func enqueue(_ track: Track, next: Bool = false) {
    enqueue([track], at: next ? .next : .end)
  }

  public func enqueue(_ tracks: [Track], at position: QueuePosition = .end) {
    guard !tracks.isEmpty else { return }
    guard !queue.isEmpty else { return play(tracks) }
    insert(tracks, at: position)
    refreshPreparation()
    updateNowPlaying()
  }

  private func insert(_ tracks: [Track], at position: QueuePosition) {
    shuffledRestart = nil
    let offset = position == .next ? index + 1 : queue.count
    queue.insert(contentsOf: tracks, at: offset)
    if shuffle && position == .next {
      // Remap existing occurrences once. Insert the batch in ranking order.
      var order = playOrder.map { $0 >= offset ? $0 + tracks.count : $0 }
      order.insert(contentsOf: offset..<(offset + tracks.count), at: cursor + 1)
      playOrder = order
    } else {
      playOrder.append(contentsOf: playOrder.count..<queue.count)
    }
  }

  public func remove(_ offset: Int) {
    guard offset != index, let source = playOrder.firstIndex(of: offset) else { return }
    shuffledRestart = nil
    queue.remove(at: offset)
    if source < cursor { cursor -= 1 }
    if shuffle {
      playOrder = playOrder.compactMap { $0 == offset ? nil : ($0 > offset ? $0 - 1 : $0) }
    } else {
      playOrder.removeLast()
    }
    refreshPreparation()
    updateNowPlaying()
  }

  public enum Direction { case up, down }

  private func adjacent(to offset: Int, _ direction: Direction) -> (Int, Int)? {
    guard queue.indices.contains(offset) else { return nil }
    let step = direction == .up ? -1 : 1
    if shuffle {
      guard let source = playOrder.firstIndex(of: offset), source > cursor,
        source + step > cursor, playOrder.indices.contains(source + step)
      else { return nil }
      return (source, source + step)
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
      playOrder.swapAt(from, to)
    } else {
      queue.swapAt(from, to)
      if cursor == from { cursor = to } else if cursor == to { cursor = from }
    }
    refreshPreparation()
    updateNowPlaying()
  }

  public func clearQueue() {
    queueID = UUID()
    requested = false
    detachItem()
    queue = []
    playOrder = []
    cursor = 0
    timeline.elapsed = 0
    timeline.duration = 0
    library.savePlayback(nil)
    updateNowPlaying()
  }

  public func next() {
    guard canAdvance else { return }
    if cursor + 1 < playOrder.count {
      cursor += 1
    } else if shuffle && queue.count > 1 {
      resetOrder(startingAt: index, next: shuffledRestart)
      cursor = 1
    } else {
      cursor = 0
    }
    load()
  }

  public func previous() {
    if (canSeek && timeline.elapsed > 3) || cursor == 0 {
      seek(to: 0)
    } else {
      cursor -= 1
      load()
    }
  }

  public func toggle() {
    guard current != nil else { return }
    switch phase {
    case .playing, .resolving, .buffering, .signingIn, .selecting:
      requested = false
      if attached { output.pause() } else { detachItem() }
      phase = .paused
    case .paused where attached:
      requested = true
      phase = .buffering
      output.play()
    case .paused, .failed:
      load(resuming: timeline.elapsed)
      return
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
    if attached { output.seek(to: seconds) }
    updateNowPlaying()
  }

  private func resetOrder(startingAt offset: Int, next: Int? = nil) {
    var order = Array(queue.indices)
    if shuffle, !order.isEmpty {
      order.swapAt(0, offset)
      if let next, let slot = order.dropFirst().firstIndex(of: next) {
        order.swapAt(1, slot)
        order[2...].shuffle()
      } else {
        order[1...].shuffle()
      }
    }
    shuffledRestart = nil
    playOrder = order
    cursor = shuffle ? 0 : offset
  }

  private func refreshPreparation() {
    // During account restoration the pending page belongs to the current track.
    guard attached else { return }
    if preloadingSuspended { return output.prepare(nil) }
    if loop == .track { return output.prepare(current) }
    guard canAdvance else { return output.prepare(nil) }
    let next = cursor + 1
    if next < playOrder.count {
      output.prepare(queue[playOrder[next]])
    } else if shuffle, queue.count > 1 {
      // Reserve only the first choice of the next round, even across pause/resume.
      let restart = shuffledRestart ?? playOrder[Int.random(in: 0..<cursor)]
      shuffledRestart = restart
      output.prepare(queue[restart])
    } else {
      output.prepare(queue.first)
    }
  }

  private func detachItem(keeping track: Track? = nil) {
    selection?.cancel()
    selection = nil
    phase = .idle
    canSeek = false
    generation = UUID()
    attached = false
    shuffledRestart = nil
    output.stop(keeping: track)
  }

  private func load(resuming position: Double = 0) {
    guard let current else { return }
    let replacing = active && !attached
    detachItem(keeping: current)
    timeline.elapsed = position
    if position == 0 { timeline.duration = Double(current.duration ?? 0) }
    requested = true
    // Only coalesce selections that interrupt an unfinished load.
    guard replacing else { return start(current, position: position) }
    phase = .selecting
    selection = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled, let self else { return }
      selection = nil
      start(current, position: position)
    }
  }

  private func start(_ current: Track, position: Double) {
    phase = .signingIn
    let revision = generation
    output.start(current, position: position, volume: volume) { [weak self] event in
      guard let self, self.generation == revision else { return }
      self.handle(event)
    }
    if phase == .signingIn { updateNowPlaying() }
  }

  public func disconnectAccount() {
    requested = false
    detachItem()
    if current != nil { phase = .paused }
    updateNowPlaying()
  }

  private func handle(_ event: PlaybackEvent) {
    switch event {
    case .connecting:
      attached = false
      canSeek = false
      phase = .resolving
    case .buffering:
      if requested { phase = .buffering }
    case .changed(let track):
      guard track.id != current?.id else { return }
      insert([track], at: .next)
      cursor += 1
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
      if timeline.duration != duration { timeline.duration = duration }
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

  private func fail(_ error: Error) {
    requested = false
    let resolving = phase == .resolving
    detachItem()
    if (error as? URLError)?.code == .timedOut {
      phase = .failed(
        resolving
          ? String(interface: "The track request timed out. Try again.")
          : String(interface: "Audio buffering timed out. Retry or choose another track."))
    } else {
      phase = .failed(error.localizedDescription)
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
    library.flush()
    if current != nil { library.savePlayback(PlaybackSnapshot(self)) }
    detachItem()
    releaseMediaKeys()
  }

  public func releaseMediaKeys() {
    if !commands.isEmpty { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
    for (command, target) in commands { command.removeTarget(target) }
    commands.removeAll()
  }
}
