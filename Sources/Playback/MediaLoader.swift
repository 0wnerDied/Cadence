import AVFoundation
import Foundation
import Music
import UniformTypeIdentifiers

// AVFoundation probes the header before requesting media. Reuse the same
// transfer for both requests. All delegate callbacks run on the serial queue.
final class MediaLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate,
  @unchecked Sendable
{
  private static let blockSize = 4 * 1024 * 1024
  private struct Block {
    let start: Int64
    var data = Data()
    var end: Int64 { start + Int64(data.count) }
  }

  private let queue = DispatchQueue(label: "Cadence.media", qos: .userInitiated)
  private let stream: Music.Stream
  private var pending: [AVAssetResourceLoadingRequest] = []
  private var block = Block(start: 0)
  private var previous: Block?
  private var transfer: URLSessionDataTask?
  private var length: Int64?
  private var limit: Int64 = 0
  private var failed = false
  private var retried = false
  private var session: URLSession?
  var duration: Int? { stream.duration }

  init(stream: Music.Stream) {
    self.stream = stream
    super.init()
    let callbacks = OperationQueue()
    callbacks.maxConcurrentOperationCount = 1
    callbacks.underlyingQueue = queue
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCache = nil
    config.timeoutIntervalForRequest = 12
    config.timeoutIntervalForResource = 35
    session = URLSession(configuration: config, delegate: self, delegateQueue: callbacks)
  }

  func item() -> AVPlayerItem {
    let asset = AVURLAsset(url: URL(string: "cadence-media://track/\(UUID()).mp4")!)
    asset.resourceLoader.setDelegate(self, queue: queue)
    let item = AVPlayerItem(asset: asset)
    item.preferredForwardBufferDuration = 6
    return item
  }

  func prepare() {
    queue.async { [self] in
      guard session != nil, transfer == nil, length == nil else { return }
      limit = Int64(Self.blockSize)
      fetch()
    }
  }

  func stop() {
    queue.async { [self] in
      session?.invalidateAndCancel()
      session = nil
      transfer = nil
      pending.removeAll()
      previous = nil
      block = Block(start: 0)
    }
  }

  func resourceLoader(
    _ resourceLoader: AVAssetResourceLoader,
    shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
  ) -> Bool {
    guard session != nil, !failed else { return false }
    pending.append(request)
    serve()
    return true
  }

  func resourceLoader(
    _ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest
  ) {
    pending.removeAll { $0 === request }
  }

  private func respond(to request: AVAssetResourceLoadingRequest) -> Int64? {
    guard !request.isCancelled, !request.isFinished else { return nil }
    guard let length else { return 0 }
    if let info = request.contentInformationRequest {
      info.contentType =
        stream.audioOnly ? UTType.mpeg4Audio.identifier : UTType.mpeg4Movie.identifier
      info.contentLength = length
      info.isByteRangeAccessSupported = true
    }
    guard let data = request.dataRequest else {
      request.finishLoading()
      return nil
    }
    let end = data.requestedOffset.addingReportingOverflow(Int64(data.requestedLength))
    guard !end.overflow, data.requestedOffset >= 0, data.requestedLength >= 0 else {
      request.finishLoading(with: URLError(.badServerResponse))
      return nil
    }
    let target = data.requestsAllDataToEndOfResource ? length : min(end.partialValue, length)
    while data.currentOffset < target {
      let offset = data.currentOffset
      let source: Block
      if offset >= block.start, offset < block.end {
        source = block
      } else if let previous, offset >= previous.start, offset < previous.end {
        source = previous
      } else {
        return offset
      }
      let range = Int(offset - source.start)..<Int(min(source.end, target) - source.start)
      data.respond(with: source.data.subdata(in: range))
      guard data.currentOffset > offset else { return nil }
    }
    request.finishLoading()
    return nil
  }

  private func serve() {
    var needed: Int64?
    pending.removeAll { request in
      guard let offset = respond(to: request) else { return true }
      if needed == nil { needed = offset }
      return false
    }
    guard let offset = needed else { return }
    if transfer != nil, offset >= block.end, offset < limit { return }
    transfer?.cancel()
    if !block.data.isEmpty { previous = block }
    block = Block(start: offset)
    limit = offset + min(Int64(Self.blockSize), (length ?? Int64.max) - offset)
    retried = false
    fetch()
  }

  private func fetch() {
    var request = URLRequest(url: stream.url)
    request.setValue(stream.userAgent, forHTTPHeaderField: "User-Agent")
    request.setValue("bytes=\(block.end)-\(limit - 1)", forHTTPHeaderField: "Range")
    transfer = session?.dataTask(with: request)
    transfer?.resume()
  }

  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
  ) {
    guard transfer === dataTask else { return completionHandler(.cancel) }
    guard let http = response as? HTTPURLResponse, http.statusCode == 206,
      let header = http.value(forHTTPHeaderField: "Content-Range"),
      let range = MediaRange(header), range.start == block.end, range.end <= limit,
      length == nil || length == range.size
    else {
      completionHandler(.cancel)
      fail(URLError(.badServerResponse))
      return
    }
    length = range.size
    limit = range.end
    completionHandler(.allow)
    serve()
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard transfer === dataTask else { return }
    guard data.count <= limit - block.end else { return fail(URLError(.dataLengthExceedsMaximum)) }
    block.data.append(data)
    serve()
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?
  ) {
    guard transfer === task else { return }
    transfer = nil
    if block.end < limit {
      let failure = error ?? URLError(.networkConnectionLost)
      if !retried, let urlError = failure as? URLError,
        [.timedOut, .networkConnectionLost].contains(urlError.code)
      {
        retried = true
        fetch()
      } else {
        fail(failure)
      }
    } else {
      serve()
    }
  }

  private func fail(_ error: Error) {
    failed = !pending.isEmpty
    transfer?.cancel()
    transfer = nil
    for request in pending { request.finishLoading(with: error) }
    pending.removeAll()
  }
}

struct MediaRange {
  let start: Int64
  let end: Int64
  let size: Int64

  init?(_ header: String) {
    guard header.hasPrefix("bytes ") else { return nil }
    let parts = header.dropFirst(6).split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2, let size = Int64(parts[1]) else { return nil }
    let span = parts[0].split(separator: "-", omittingEmptySubsequences: false)
    guard span.count == 2, let start = Int64(span[0]), let last = Int64(span[1]),
      start >= 0, start <= last, last < size
    else { return nil }
    self.start = start
    self.end = last + 1
    self.size = size
  }
}
