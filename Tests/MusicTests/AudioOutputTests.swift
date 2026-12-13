import AVFoundation
import Foundation
import Testing

@testable import Music
@testable import Playback

@MainActor private final class AccountStub: PlaybackAccount {
  var connected = true
  var waiting: (@MainActor (Result<Void, Error>) -> Void)?

  func requireSignIn(_ ready: @escaping @MainActor (Result<Void, Error>) -> Void) {
    if connected { ready(.success(())) } else { waiting = ready }
  }

  func cancelPendingPlayback() { waiting = nil }
}

@MainActor private final class LoadProbe {
  var ids: [String] = []
  var suspended: CheckedContinuation<Void, Never>?

  func begin(_ id: String) async {
    ids.append(id)
    if ids.count == 1 {
      await withCheckedContinuation { suspended = $0 }
    }
  }

  func finish() {
    suspended?.resume()
    suspended = nil
  }
}

private func song(_ id: String = "ALsvdSA9tOU", time: String? = "0:05") throws -> Track {
  try #require(Track.fromMusicPage(id: id, title: id, artist: "", image: nil, time: time))
}

private func writeSilence() throws -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString + ".m4a")
  let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
  let file = try AVAudioFile(
    forWriting: url,
    settings: [
      AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
    ])
  let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 220500))
  buffer.frameLength = buffer.frameCapacity
  let channel = try #require(buffer.floatChannelData?[0])
  channel.update(repeating: 0, count: Int(buffer.frameLength))
  try file.write(from: buffer)
  return url
}

private func silence() throws -> Data {
  let url = try writeSilence()
  defer { try? FileManager.default.removeItem(at: url) }
  return try Data(contentsOf: url)
}

@MainActor private func eventually(_ condition: () -> Bool) async throws {
  let deadline = ContinuousClock.now.advanced(by: .seconds(6))
  while !condition() && ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(25))
  }
  try #require(condition())
}

@Test @MainActor func firstSelectionWaitsForLoginAndUsesTheDecodedDuration() async throws {
  let account = AccountStub()
  account.connected = false
  let audio = try silence()
  let output = AudioOutput(
    account: account,
    load: { _, buffering in
      try await buffering(Data(), 0.4)
      try await buffering(audio, 1)
    })
  defer { output.stop(keeping: nil) }
  var connecting = false
  var buffering = false
  var seconds = 0.0
  var length = 0.0
  output.start(try song(time: nil), position: 2, volume: 0) { event in
    switch event {
    case .connecting: connecting = true
    case .buffering: buffering = true
    case .position(let elapsed, let duration, _):
      seconds = elapsed
      length = duration
    case .failed: Issue.record("Native cold start failed")
    default: break
    }
  }
  #expect(!connecting)
  let ready = try #require(account.waiting)
  account.connected = true
  ready(.success(()))
  try await eventually { seconds > 2.1 }
  #expect(connecting && buffering)
  #expect(abs(length - 5) < 0.2)
}

@Test @MainActor func earlySelectionAdoptsAnInFlightLoad() async throws {
  let probe = LoadProbe()
  let audio = try silence()
  let output = AudioOutput(
    account: AccountStub(),
    load: { id, buffering in
      try await buffering(Data(), 0.4)
      await probe.begin(id)
      try await buffering(audio, 1)
    })
  defer {
    probe.finish()
    output.stop(keeping: nil)
  }
  let track = try song()
  output.prepare(track)
  try await eventually { probe.suspended != nil }
  output.stop(keeping: track)
  var started = false
  var buffering = false
  output.start(track, position: 0, volume: 0) { event in
    if case .buffering(let fraction) = event, fraction == 0.4 { buffering = true }
    if case .playing = event { started = true }
  }
  #expect(buffering && !started)
  probe.finish()
  try await eventually { started }
  #expect(probe.ids == [track.id])
}

@Test @MainActor func newSelectionIgnoresLateResults() async throws {
  let probe = LoadProbe()
  let audio = try silence()
  let output = AudioOutput(
    account: AccountStub(),
    load: { id, buffering in
      await probe.begin(id)
      try await buffering(audio, 1)
    })
  defer {
    probe.finish()
    output.stop(keeping: nil)
  }
  let track = try song()
  let next = try song("dvgZkm1xWPE")
  output.start(track, position: 0, volume: 0) { event in
    if case .connecting = event { return }
    Issue.record("Superseded selection delivered an event")
  }
  try await eventually { probe.suspended != nil }
  output.stop(keeping: next)
  var playing = false
  output.start(next, position: 0, volume: 0) { event in
    if case .playing = event { playing = true }
  }
  probe.finish()
  try await eventually { playing }
  #expect(probe.ids == [track.id, next.id])
}

@Test @MainActor func stoppedSelectionCannotStartAfterLoginCompletes() throws {
  let account = AccountStub()
  account.connected = false
  let output = AudioOutput(
    account: account,
    load: { _, _ in
      Issue.record("An obsolete login started a lookup")
      throw CancellationError()
    })
  output.start(try song(), position: 0, volume: 0) { _ in
    Issue.record("An obsolete login changed playback")
  }
  let lateLogin = try #require(account.waiting)
  output.stop(keeping: nil)
  #expect(account.waiting == nil)
  account.connected = true
  lateLogin(.success(()))
  #expect(!output.nativeReady)
}

@Test @MainActor func clearingTheQueueCancelsAnActiveRequest() async throws {
  let probe = LoadProbe()
  let output = AudioOutput(
    account: AccountStub(),
    load: { id, _ in
      await probe.begin(id)
      try Task.checkCancellation()
      Issue.record("Clearing the queue left the loader running")
      throw AudioFailure.unavailable
    })
  defer {
    probe.finish()
    output.stop(keeping: nil)
  }
  let suite = "CadenceTests-" + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let player = Player(client: MusicClient(), library: Library(defaults: defaults), output: output)
  defer { player.shutdown() }
  player.play([try song()])
  try await eventually { probe.suspended != nil }
  #expect(player.phase == .resolving)
  player.clearQueue()
  probe.finish()
  try await Task.sleep(for: .milliseconds(60))
  #expect(player.phase == .idle)
  #expect(player.current == nil)
  #expect(!output.nativeReady)
}

@Test @MainActor func invalidAudioFailsAndCanBeRetried() async throws {
  let audio = try silence()
  let output = AudioOutput(
    account: AccountStub(), load: { _, accept in try await accept(audio, 1) })
  defer { output.stop(keeping: nil) }
  var failed = false
  output.start(try song(time: "4:02"), position: 0, volume: 0) { event in
    if case .failed(AudioFailure.invalidAudio) = event { failed = true }
    if case .playing = event { Issue.record("Mismatched audio started") }
  }
  try await eventually { failed }
  let track = try song()
  output.stop(keeping: track)
  var playing = false
  output.start(track, position: 0, volume: 0) { event in
    if case .playing = event { playing = true }
  }
  try await eventually { playing }
}

@Test @MainActor func nativePlaybackConsumesOnlyThePreparedTrack() async throws {
  let audio = try silence()
  let output = AudioOutput(
    account: AccountStub(), load: { _, accept in try await accept(audio, 1) })
  defer { output.stop(keeping: nil) }
  let track = try song()
  output.prepare(track)
  try await eventually { output.nativeReady }
  output.stop(keeping: track)
  var elapsed = 0.0
  var ended = false
  var paused = false
  output.start(track, position: 0, volume: 0) { event in
    switch event {
    case .position(let position, _, _): elapsed = position
    case .paused: paused = true
    case .ended: ended = true
    case .failed: Issue.record("Failed to play a silent local audio file")
    default: break
    }
  }
  try await eventually { elapsed > 0 }
  output.pause()
  #expect(paused)
  for offset in 0...400 { output.seek(to: Double(offset) / 100) }
  try await eventually { elapsed >= 3.99 }
  output.play()
  try await eventually { ended }
  output.prepare(track)
  output.stop(keeping: track)
  #expect(output.nativeReady)
  elapsed = 0
  output.start(track, position: 0, volume: 0) { event in
    if case .position(let position, _, _) = event { elapsed = position }
  }
  try await eventually { elapsed > 0.1 }
  #expect(elapsed < 2)
}

@Test @MainActor func signingOutInvalidatesPreparedAudio() async throws {
  let audio = try silence()
  let account = AccountStub()
  let output = AudioOutput(account: account, load: { _, accept in try await accept(audio, 1) })
  defer { output.stop(keeping: nil) }
  let track = try song()
  output.prepare(track)
  try await eventually { output.nativeReady }
  account.connected = false
  output.stop(keeping: track)
  var cancelled = false
  output.start(track, position: 0, volume: 0) { event in
    if case .cancelled = event { cancelled = true }
    if case .playing = event { Issue.record("Signed-out account started playback") }
  }
  #expect(!output.nativeReady)
  let ready = try #require(account.waiting)
  ready(.failure(CancellationError()))
  #expect(cancelled)
}

@Test func onlyCompleteBoundedAudioEntersMemory() throws {
  let url = try #require(URL(string: "https://example.org/audio"))
  func accepted(
    size: Int, status: Int = 206, range: String? = nil, type: String = "audio/mp4"
  ) throws -> Int? {
    var fields = ["Content-Type": type, "Content-Length": String(size)]
    fields["Content-Range"] = range
    let response = try #require(
      HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields))
    return try? TrackBuffer.validate(response, from: 0, total: nil).total
  }
  #expect(try accepted(size: 150, range: "bytes 0-149/150") == 150)
  #expect(try accepted(size: 150, range: "bytes 0-149/500") == nil)
  #expect(try accepted(size: 150, range: "bytes 12-161/162") == nil)
  #expect(try accepted(size: 150) == nil)
  #expect(try accepted(size: 150, status: 200, type: "video/mp4") == nil)
  #expect(try accepted(size: 0, status: 200) == nil)
  #expect(try accepted(size: TrackBuffer.limit, status: 200) == TrackBuffer.limit)
  #expect(try accepted(size: TrackBuffer.limit + 1, status: 200) == nil)
}

private func streamableAudio() async throws -> Data {
  let input = try writeSilence()
  let output = input.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".m4a")
  defer {
    try? FileManager.default.removeItem(at: input)
    try? FileManager.default.removeItem(at: output)
  }
  let session = try #require(
    AVAssetExportSession(asset: AVURLAsset(url: input), presetName: AVAssetExportPresetPassthrough))
  session.shouldOptimizeForNetworkUse = true
  if #available(macOS 15, *) {
    try await session.export(to: output, as: .m4a)
  } else {
    session.outputURL = output
    session.outputFileType = .m4a
    await session.export()
  }
  return try Data(contentsOf: output)
}

@Test @MainActor func startsFromPrefixAndWaitsForUnbufferedSeek() async throws {
  let probe = LoadProbe()
  let audio = try await streamableAudio()
  let parser = AudioPackets()
  var cut = 0
  while parser.duration < 1.2 && cut < audio.count {
    let end = min(audio.count, cut + 64)
    try parser.parse(Data(audio[cut..<end]))
    cut = end
  }
  try #require(parser.duration >= 1 && parser.duration < 4)
  let prefix = audio.prefix(cut)
  let tail = Data(audio.dropFirst(cut))
  let output = AudioOutput(
    account: AccountStub(),
    load: { id, accept in
      try await accept(prefix, Double(prefix.count) / Double(audio.count))
      await probe.begin(id)
      try await accept(tail, 1)
    })
  defer {
    probe.finish()
    output.stop(keeping: nil)
  }
  var starts = 0
  var seconds = 0.0
  var waiting = false
  var ended = false
  output.start(try song(), position: 0, volume: 0) { event in
    switch event {
    case .position(let value, _, _): seconds = value
    case .playing: starts += 1
    case .buffering(let fraction): if fraction != nil && starts > 0 { waiting = true }
    case .ended: ended = true
    case .failed(let error): Issue.record("Stream error: \(error)")
    default: break
    }
  }
  try await eventually { probe.suspended != nil && seconds > 0.1 }
  #expect(starts == 1)
  output.seek(to: 4.35)
  try await eventually { waiting }
  #expect(!ended)
  probe.finish()
  try await eventually { starts == 2 && seconds > 4 }
  try await eventually { ended }
}

@Test func partialResponsesMustBeContiguousAndKeepTheSameLength() throws {
  let url = try #require(URL(string: "https://example.org/audio"))
  let head = TrackBuffer.initialSize
  let total = head + 1234
  func response(_ range: String, _ size: Int) throws -> HTTPURLResponse {
    try #require(
      HTTPURLResponse(
        url: url, statusCode: 206, httpVersion: "HTTP/1.1",
        headerFields: [
          "Content-Type": "audio/mp4", "Content-Length": String(size),
          "Content-Range": "bytes \(range)",
        ]))
  }
  let first = try response("0-\(head-1)/\(total)", head)
  let next = try response("\(head)-\(total-1)/\(total)", total - head)
  #expect(try TrackBuffer.validate(first, from: 0, total: nil).end == head)
  #expect(try TrackBuffer.validate(next, from: head, total: total).end == total)
  #expect(throws: AudioFailure.self) {
    try TrackBuffer.validate(next, from: head - 1, total: total)
  }
  #expect(throws: AudioFailure.self) {
    try TrackBuffer.validate(next, from: head, total: total + 1)
  }
  #expect(throws: AudioFailure.self) { try TrackBuffer.validate(first, from: head, total: total) }
}
