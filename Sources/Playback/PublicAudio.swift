import Foundation

/// Use a small pool of one, with exclusive access for each request. An
/// interrupted request discards its process, so a late reply cannot leak
/// into the next selection.
actor PublicAudio {
  static let shared = PublicAudio()
  private var idle: Worker?
  private var resolving = false
  private var expiry: Task<Void, Never>?

  func warm() {
    guard !resolving, idle == nil, !ProcessInfo.processInfo.isLowPowerModeEnabled,
      let worker = try? Worker()
    else { return }
    park(worker, for: .seconds(60))
  }

  func release() {
    expiry?.cancel()
    expiry = nil
    idle?.stop()
    idle = nil
  }

  private func park(_ worker: Worker, for interval: Duration) {
    release()
    idle = worker
    expiry = Task {
      try? await Task.sleep(for: interval)
      guard !Task.isCancelled else { return }
      release()
    }
  }

  func resolve(_ id: String) async -> URL? {
    guard !Task.isCancelled, id.utf8.count == 11, !id.contains(where: \.isNewline) else {
      return nil
    }
    resolving = true
    defer { resolving = false }
    let existing = idle
    idle = nil
    expiry?.cancel()
    expiry = nil
    let reused = existing?.process.isRunning == true
    guard let worker = reused ? existing : try? Worker() else { return nil }
    let result = await worker.request(id)
    guard !Task.isCancelled, let result else {
      worker.stop()
      if reused && !Task.isCancelled { return await resolve(id) }
      return nil
    }
    guard let url = URL(string: result), url.scheme == "https",
      url.host()?.hasSuffix(".googlevideo.com") == true,
      url.user == nil, url.password == nil, url.port == nil || url.port == 443
    else {
      worker.stop()
      return nil
    }
    if !ProcessInfo.processInfo.isLowPowerModeEnabled {
      park(worker, for: .seconds(12))
    } else {
      worker.stop()
    }
    return url
  }
}

private final class Worker: Sendable {
  let process = Process()
  private let input = Pipe()
  private let output = Pipe()

  init() throws {
    guard let root = Bundle.main.executableURL?.deletingLastPathComponent() else {
      throw AudioFailure.unavailable
    }
    process.executableURL = root.appendingPathComponent("CadenceAudio")
    process.qualityOfService = .userInitiated
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    try process.run()
  }

  func stop() {
    if process.isRunning { process.terminate() }
  }

  func request(_ id: String) async -> String? {
    await withTaskCancellationHandler {
      await Task.detached(priority: .userInitiated) { [self] in
        do {
          try input.fileHandleForWriting.write(contentsOf: Data((id + "\n").utf8))
          // A Foundation read may wait for the full requested size. A pipe
          // read returns as soon as a partial or complete line is available.
          let fd = output.fileHandleForReading.fileDescriptor
          var buffer = [UInt8](repeating: 0, count: 8193)
          var used = 0
          while used < buffer.count {
            let count = buffer.withUnsafeMutableBytes { raw in
              Darwin.read(fd, raw.baseAddress!.advanced(by: used), raw.count - used)
            }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            used += count
            if buffer[used - 1] == 10 {
              return String(bytes: buffer[..<(used - 1)], encoding: .utf8)
            }
          }
        } catch {}
        return nil
      }.value
    } onCancel: {
      self.stop()
    }
  }
}
