import Foundation
import Music

enum AudioFailure: LocalizedError {
  case unavailable, invalidAudio, incomplete, tooLarge

  var errorDescription: String? {
    switch self {
    case .unavailable: String(interface: "Could not get a public audio stream for this track.")
    case .invalidAudio:
      String(interface: "The audio could not be decoded or its duration did not match.")
    case .incomplete: String(interface: "The audio response was incomplete. Try again.")
    case .tooLarge: String(interface: "This track exceeds the audio buffer limit.")
    }
  }
}

enum TrackBuffer {
  static let limit = 16 * 1024 * 1024

  static let initialSize = 128 * 1024
  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = 45
    config.timeoutIntervalForRequest = 15
    return URLSession(configuration: config)
  }()

  static func load(_ id: String, receive: @escaping AudioOutput.Receiver) async throws {
    guard let url = await PublicAudio.shared.resolve(id) else { throw AudioFailure.unavailable }
    try Task.checkCancellation()
    try await receive(Data(), 0)
    var transfer = Transfer()
    var retried = false
    while !transfer.complete {
      try Task.checkCancellation()
      do {
        try await transfer.fetch(url, receive: receive)
      } catch let error as URLError where !retried && error.code == .networkConnectionLost {
        // Only complete chunks advance the offset. Resume at the first byte
        // the decoder has not consumed.
        retried = true
      }
    }
  }

  private struct Transfer {
    var offset = 0
    var total: Int?
    var complete: Bool { offset == total }

    mutating func fetch(_ url: URL, receive: AudioOutput.Receiver) async throws {
      let start = offset
      var request = URLRequest(url: url)
      let end = total ?? initialSize
      request.setValue("bytes=\(start)-\(end-1)", forHTTPHeaderField: "Range")
      let (bytes, response) = try await session.bytes(for: request)
      defer { bytes.task.cancel() }
      guard let http = response as? HTTPURLResponse else { throw AudioFailure.unavailable }
      let range = try validate(http, from: start, total: total)
      var cursor = start
      var chunk = Data(capacity: initialSize)
      for try await byte in bytes {
        guard cursor < range.end else { throw AudioFailure.incomplete }
        chunk.append(byte)
        cursor += 1
        if chunk.count == initialSize && cursor < range.end {
          try Task.checkCancellation()
          try await receive(chunk, Double(cursor) / Double(range.total))
          offset = cursor
          total = range.total
          chunk.removeAll(keepingCapacity: true)
        }
      }
      try Task.checkCancellation()
      guard cursor == range.end else { throw AudioFailure.incomplete }
      try await receive(chunk, Double(cursor) / Double(range.total))
      offset = cursor
      total = range.total
    }
  }

  static func validate(_ response: HTTPURLResponse, from start: Int, total: Int?) throws -> (
    end: Int, total: Int
  ) {
    guard response.mimeType == "audio/mp4", (0..<limit).contains(start) else {
      throw AudioFailure.unavailable
    }
    let size = response.expectedContentLength
    guard size > 0 else { throw AudioFailure.incomplete }
    guard size <= limit - start else { throw AudioFailure.tooLarge }
    let end = start + Int(size)
    if response.statusCode == 200 && start == 0 && total == nil { return (end, end) }
    guard response.statusCode == 206,
      let header = response.value(forHTTPHeaderField: "Content-Range"),
      let length = header.split(separator: "/").last.flatMap({ Int($0) }),
      header == "bytes \(start)-\(end-1)/\(length)", end <= length
    else { throw AudioFailure.incomplete }
    guard length <= limit else { throw AudioFailure.tooLarge }
    if let total {
      guard total == length && end == length else { throw AudioFailure.incomplete }
    } else if start != 0 || end != min(initialSize, length) {
      throw AudioFailure.incomplete
    }
    return (end, length)
  }
}
