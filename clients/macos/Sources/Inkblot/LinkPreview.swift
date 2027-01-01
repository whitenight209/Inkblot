import AppKit
import CryptoKit
import LinkPresentation

// Preview data stays outside the note, undo history, and sync payload.
struct LinkPreview: Codable, Sendable {
  var title: String?
  var image: Data?
  var icon: Data?

  private static func file(_ url: URL) -> URL {
    let key = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    return (Session.demo ?? URL.cachesDirectory.appending(path: "InkblotNative"))
      .appending(path: "LinkPreviews").appending(path: key)
  }

  static func cached(_ url: URL) -> LinkPreview? {
    guard let data = try? Data(contentsOf: file(url)) else { return nil }
    return try? PropertyListDecoder().decode(Self.self, from: data)
  }

  func save(_ url: URL) {
    let file = Self.file(url)
    guard let data = try? PropertyListEncoder().encode(self) else { return }
    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: file, options: .atomic)
  }

  private static func scaled(_ item: NSItemProvider?, limit: CGFloat) async -> Data? {
    guard let item, item.canLoadObject(ofClass: NSImage.self) else { return nil }
    return await withCheckedContinuation { continuation in
      item.loadObject(ofClass: NSImage.self) { image, _ in
        guard let image = image as? NSImage, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { continuation.resume(returning: nil); return }
        let scale = min(1, limit / CGFloat(max(cg.width, cg.height)))
        let w = max(1, Int(CGFloat(cg.width) * scale)), h = max(1, Int(CGFloat(cg.height) * scale))
        guard let canvas = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
          bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { continuation.resume(returning: nil); return }
        canvas.interpolationQuality = .high
        canvas.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        continuation.resume(returning: canvas.makeImage().flatMap {
          NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:])
        })
      }
    }
  }

  static func fetch(_ url: URL) async -> LinkPreview? {
    let provider = LPMetadataProvider()
    provider.timeout = 10
    guard let data = try? await provider.startFetchingMetadata(for: url), !Task.isCancelled else { return nil }
    let title = data.title?.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    async let image = scaled(data.imageProvider, limit: 420)
    async let icon = scaled(data.iconProvider, limit: 64)
    let preview = await LinkPreview(title: title.map { String($0.prefix(240)) }, image: image, icon: icon)
    guard preview.title?.isEmpty == false || preview.image != nil || preview.icon != nil else { return nil }
    return preview
  }
}

@MainActor final class LinkPreviews {
  private(set) var results = [URL: LinkPreview]()
  private var loads = [URL: Task<Void, Never>]()
  private var checked = Set<URL>()
  var changed: ((URL) -> Void)?

  func retainOnly(_ urls: Set<URL>) {
    for key in loads.keys.filter({ !urls.contains($0) }) {
      loads.removeValue(forKey: key)?.cancel()
    }
    checked.formIntersection(urls)
    results = results.filter { urls.contains($0.key) }
  }

  // Opening a synced or imported document never contacts its links. Allow
  // network access only on a paste, an explicit conversion, or a refresh.
  func load(_ url: URL, network: Bool = false, refresh: Bool = false) {
    if !network && !checked.insert(url).inserted { return }
    if network { checked.insert(url) }
    if !refresh && results[url] != nil { return }
    loads[url]?.cancel()
    loads[url] = Task { [weak self] in
      var preview: LinkPreview?
      if !refresh {
        preview = await DocumentWork.run(priority: .utility) { LinkPreview.cached(url) } ?? nil
      }
      if preview == nil, network, !Task.isCancelled {
        preview = await LinkPreview.fetch(url)
        if let preview, !Task.isCancelled { _ = await DocumentWork.run(priority: .utility) { preview.save(url) } }
      }
      guard !Task.isCancelled, let self else { return }
      loads[url] = nil
      if let preview {
        results[url] = preview
        changed?(url)
      }
    }
  }
}
