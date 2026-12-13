import Foundation

// Run one bounded, cancellable lookup. The media URL only travels over the pipe.
enum PublicAudio {
  static func resolve(_ id: String) async -> URL? {
    guard !Task.isCancelled,
      let executable = Bundle.main.executableURL?
        .deletingLastPathComponent().appendingPathComponent("CadenceAudio")
    else { return nil }
    let process = Process()
    let pipe = Pipe()
    process.executableURL = executable
    process.arguments = [id]
    process.qualityOfService = .utility
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        process.terminationHandler = { child in
          guard child.terminationReason == .exit, child.terminationStatus == 0,
            let data = try? pipe.fileHandleForReading.readToEnd(), !data.isEmpty,
            let address = String(data: data, encoding: .utf8),
            let url = URL(string: address), url.scheme == "https",
            url.host()?.hasSuffix(".googlevideo.com") == true,
            url.user == nil, url.password == nil, url.port == nil || url.port == 443
          else { return continuation.resume(returning: nil) }
          continuation.resume(returning: url)
        }
        do {
          try process.run()
          if Task.isCancelled && process.isRunning { process.terminate() }
        } catch {
          continuation.resume(returning: nil)
        }
      }
    } onCancel: {
      if process.isRunning { process.terminate() }
    }
  }
}
