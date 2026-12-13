import ImageIO
import SwiftUI

@MainActor private final class CoverCache {
  static let shared = CoverCache()
  private let byteLimit = 24 * 1024 * 1024
  private let countLimit = 512
  private var images: [Cover: CGImage] = [:]
  private var order: [Cover] = []
  private var bytes = 0
  private let session: URLSession
  private typealias Load = Task<CGImage?, Never>
  private var pending: [Cover: (task: Load, readers: Int)] = [:]

  init() {
    let config = URLSessionConfiguration.ephemeral
    config.httpMaximumConnectionsPerHost = 6
    config.timeoutIntervalForRequest = 15
    config.httpCookieStorage = nil
    config.urlCache = nil
    session = URLSession(configuration: config)
  }

  func cached(_ cover: Cover) -> CGImage? {
    images[cover]
  }

  func purge() {
    images.removeAll()
    order.removeAll()
    bytes = 0
  }

  private func retain(_ image: CGImage, for cover: Cover) {
    guard image.bytesPerRow > 0, image.height <= byteLimit / image.bytesPerRow,
      images[cover] == nil
    else { return }
    let cost = image.height * image.bytesPerRow
    // Evict before insertion. Cache hits on the scrolling path only need a lookup.
    for key in order {
      if bytes <= byteLimit - cost, images.count < countLimit { break }
      if let old = images.removeValue(forKey: key) {
        bytes -= old.height * old.bytesPerRow
      }
    }
    order.removeFirst(order.count - images.count)
    order.append(cover)
    images[cover] = image
    bytes += cost
  }

  func image(at cover: Cover) async -> CGImage? {
    if let image = cached(cover) { return image }
    guard !Task.isCancelled else { return nil }
    let task =
      pending[cover]?.task
      ?? Load { [session] in
        if let sized = cover.resized,
          let image = await Self.fetch(sized, using: session)
        {
          return image
        }
        return await Self.fetch(cover, using: session)
      }
    pending[cover] = (task, (pending[cover]?.readers ?? 0) + 1)
    let image = await withTaskCancellationHandler {
      await task.value
    } onCancel: {
      Task { @MainActor in
        guard self.pending[cover]?.task == task else { return }
        self.pending[cover]?.readers -= 1
        if self.pending[cover]?.readers == 0 {
          self.pending[cover] = nil
          task.cancel()
        }
      }
    }
    guard pending[cover]?.task == task else { return image }
    pending[cover] = nil
    if let image { retain(image, for: cover) }
    return image
  }

  private nonisolated static func fetch(_ cover: Cover, using session: URLSession) async -> CGImage?
  {
    guard !Task.isCancelled,
      let (file, response) = try? await session.download(from: cover.url)
    else { return nil }
    defer { try? FileManager.default.removeItem(at: file) }
    guard !Task.isCancelled, (response as? HTTPURLResponse)?.statusCode == 200,
      let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
      size <= 8 * 1024 * 1024,
      let source = CGImageSourceCreateWithURL(file as CFURL, nil)
    else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: cover.pixels,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }
}

private struct Cover: Hashable, Sendable {
  let url: URL
  let pixels: Int

  var resized: Cover? {
    guard url.scheme == "https",
      let host = url.host, host.hasSuffix(".googleusercontent.com") || host.hasSuffix(".ggpht.com"),
      var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.query == nil,
      let dimensions = parts.percentEncodedPath.lastIndex(of: "=")
    else { return nil }
    let path = parts.percentEncodedPath
    let fields = path[path.index(after: dimensions)...].split(separator: "-", maxSplits: 2)
    guard fields.count >= 2, fields[0].first == "w", fields[1].first == "h",
      let width = Int(fields[0].dropFirst()), width > 0, Int(fields[1].dropFirst()) == width,
      width != pixels, max(width, pixels) > 128
    else { return nil }
    let suffix = fields.count == 3 ? "-\(fields[2])" : ""
    parts.percentEncodedPath = "\(path[...dimensions])w\(pixels)-h\(pixels)\(suffix)"
    return parts.url.map { Cover(url: $0, pixels: pixels) }
  }
}

struct Artwork: View {
  enum Kind { case cover, artist, avatar }

  static func purgeCache() { CoverCache.shared.purge() }

  @Environment(\.palette) private var palette
  @Environment(\.displayScale) private var scale
  let url: URL?
  let size: CGFloat
  var kind = Kind.cover
  var showNote = true
  var deferLoading = false
  @State private var loaded: (Cover, CGImage)?

  var body: some View {
    let round = kind != .cover
    // Bucket thumbnails by backing pixels. Stage artwork shares the backdrop image.
    let pixels = size > 260 ? 1024 : Int(min(32, max(1, (size * scale / 32).rounded(.up)))) * 32
    let cover = url.map { Cover(url: $0, pixels: pixels) }
    let cached = cover.flatMap { key in
      loaded?.0 == key ? loaded?.1 : CoverCache.shared.cached(key)
    }
    ZStack {
      if let image = cached {
        Image(decorative: image, scale: 1).resizable().scaledToFill()
      } else {
        Color.secondary.opacity(0.09)
          .task(id: cover) {
            guard let cover, !Task.isCancelled else { return }
            if deferLoading {
              try? await Task.sleep(for: .milliseconds(60))
              guard !Task.isCancelled else { return }
            }
            var image = await CoverCache.shared.image(at: cover)
            if image == nil, kind == .avatar, !Task.isCancelled {
              try? await Task.sleep(for: .seconds(1))
              image = await CoverCache.shared.image(at: cover)
            }
            if let image, !Task.isCancelled {
              loaded = (cover, image)
            }
          }
        if showNote {
          Image(systemName: round ? "person.fill" : "music.note")
            .font(.system(size: size * (round ? 0.5 : 0.33)))
            .foregroundStyle(.secondary)
        }
      }
    }
    .frame(width: size, height: size)
    .clipShape(
      RoundedRectangle(
        cornerRadius: round ? size / 2 : min(palette.theme.radius, size * 0.19),
        style: round ? .circular : .continuous)
    )
    .onDisappear { loaded = nil }
    .accessibilityHidden(true)
  }
}

struct CoverBackdrop: View {
  @Environment(\.palette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var tint: Color?
  let url: URL?

  var body: some View {
    GeometryReader { geo in
      let shade = tint ?? palette.accent
      let radius = max(geo.size.width, geo.size.height)
      ZStack {
        palette.base
        RadialGradient(
          colors: [shade.opacity(palette.mode == .dark ? 0.42 : 0.28), .clear],
          center: UnitPoint(x: 0.23, y: 0.32), startRadius: 0, endRadius: radius * 0.63)
        RadialGradient(
          colors: [shade.opacity(0.12), .clear],
          center: UnitPoint(x: 1, y: 1), startRadius: 0, endRadius: radius * 0.62)
      }
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: tint)
    }
    .task(id: url) {
      guard let url, let image = await CoverCache.shared.image(at: Cover(url: url, pixels: 1024))
      else {
        if !Task.isCancelled { tint = nil }
        return
      }
      let color = await Self.sample(image)
      if !Task.isCancelled { tint = color }
    }
  }

  // Give colorful pixels more weight than neutral borders and lettering.
  private nonisolated static func sample(_ image: CGImage) async -> Color? {
    let size = 16
    guard
      let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.interpolationQuality = .medium
    context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    var sum = SIMD3<Double>.zero
    var total = 0.0
    for i in stride(from: 0, to: size * size * 4, by: 4) {
      let rgb = SIMD3(Double(bytes[i]), Double(bytes[i + 1]), Double(bytes[i + 2])) / 255
      let chroma = rgb.max() - rgb.min()
      sum += rgb * chroma * chroma
      total += chroma * chroma
    }
    guard total > 0 else { return nil }
    let color = sum / total
    return Color(red: color.x, green: color.y, blue: color.z)
  }
}
