import AppKit

enum LinkDisplay: String, CaseIterable {
  case url, inline, card
  var label: String {
    switch self {
    case .url: "URL"
    case .inline: "인라인"
    case .card: "카드"
    }
  }
}

struct EditorLink: Equatable {
  let url: URL
  let range: NSRange
  let display: LinkDisplay
  let table: Bool

  var youtube: Bool { Embed.youtubeID(url) != nil }
  var domain: String { url.host(percentEncoded: false) ?? url.absoluteString }
  var fallback: String {
    if youtube { return "YouTube" }
    let path = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
    return path.isEmpty || path == "/" ? domain : path
  }

  static func links(_ frame: TreeFrame) -> [EditorLink] {
    let tables = frame.runs.filter { $0.style == "table" }
    return frame.runs.compactMap { run in
      let display: LinkDisplay
      switch run.style {
      case "linkCard": display = .card
      case "linkInline": display = .inline
      case "link": display = .url
      default: return nil
      }
      guard let url = Embed.web(run.value) else { return nil }
      return EditorLink(url: url, range: NSRange(location: Int(run.start), length: Int(run.end - run.start)),
        display: display, table: tables.contains { $0.start <= run.start && run.end <= $0.end })
    }
  }
}

// A TextKit attachment occupies one character even when the title changes.
// The natural line height, hit testing and wrapping remain owned by TextKit.
final class LinkAttachment: NSTextAttachmentCell {
  let size: NSSize
  let card: Bool
  let titleText: String
  let domain: String
  let preview: NSImage?
  let icon: NSImage?
  let video: Bool
  let pointSize: CGFloat
  var hasThumbnail: Bool { preview != nil }

  init(link: EditorLink, metadata: LinkPreview?, width: CGFloat, pointSize: CGFloat) {
    card = link.display == .card
    video = link.youtube
    self.pointSize = pointSize
    titleText = metadata?.title.flatMap { $0.isEmpty ? nil : $0 } ?? link.fallback
    domain = link.domain
    preview = metadata?.image.flatMap(NSImage.init(data:))
    icon = metadata?.icon.flatMap(NSImage.init(data:))
    let length = (titleText as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: pointSize, weight: .medium)]).width
    size = card ? NSSize(width: min(560, width), height: 104)
      : NSSize(width: min(width, 320, ceil(length) + 35), height: ceil(pointSize + 7))
    super.init(textCell: "")
  }
  required init(coder: NSCoder) { fatalError("Link attachments are projected from the document") }
  override var cellSize: NSSize { size }
  override func cellBaselineOffset() -> NSPoint { NSPoint(x: 0, y: card ? -4 : -5) }

  override func draw(withFrame frame: NSRect, in controlView: NSView?) {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let box = frame.insetBy(dx: 1, dy: card ? 5 : 1)
    let radius: CGFloat = card ? 12 : 5
    let shape = NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius)
    (card ? NSColor.labelColor.withAlphaComponent(0.035) : NSColor.controlAccentColor.withAlphaComponent(0.10)).setFill()
    shape.fill()
    shape.addClip()
    func draw(_ image: NSImage?, _ rect: NSRect) {
      image?.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    func symbol(_ name: String, _ color: NSColor, in rect: NSRect) {
      draw(NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(paletteColors: [color])), rect)
    }
    func text(_ string: String, _ font: NSFont, _ color: NSColor, _ x: CGFloat, _ centerY: CGFloat) {
      let p = NSMutableParagraphStyle()
      p.lineBreakMode = .byTruncatingTail
      let h = ceil(font.ascender - font.descender + font.leading)
      let r = NSRect(x: x, y: floor(centerY - h / 2), width: max(0, box.maxX - x - 8), height: h + 1)
      (string as NSString).draw(in: r, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
    }
    if !card {
      let spot = NSRect(x: box.minX + 5, y: box.midY - 7, width: 14, height: 14)
      if let icon { draw(icon, spot) } else { symbol(video ? "play.circle.fill" : "link", .linkColor, in: spot) }
      text(titleText, .systemFont(ofSize: pointSize, weight: .medium), .linkColor, box.minX + 23, box.midY)
      return
    }
    let media = NSRect(x: box.minX, y: box.minY, width: min(146, floor(box.width * 0.32)), height: box.height)
    NSColor.labelColor.withAlphaComponent(0.04).setFill()
    media.fill()
    if let preview, preview.size.width > 0, preview.size.height > 0 {
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(rect: media).addClip()
      let scale = max(media.width / preview.size.width, media.height / preview.size.height)
      let w = preview.size.width * scale, h = preview.size.height * scale
      draw(preview, NSRect(x: media.midX - w / 2, y: media.midY - h / 2, width: w, height: h))
      NSGraphicsContext.restoreGraphicsState()
    } else if !video {
      let spot = NSRect(x: media.midX - 16, y: media.midY - 16, width: 32, height: 32)
      if let icon { draw(icon, spot) } else { symbol("globe", .secondaryLabelColor, in: spot) }
    }
    if video {
      let play = NSRect(x: media.midX - 22, y: media.midY - 15, width: 44, height: 30)
      NSColor.systemRed.setFill()
      NSBezierPath(roundedRect: play, xRadius: 8, yRadius: 8).fill()
      symbol("play.fill", .white, in: play.insetBy(dx: 15, dy: 8))
    }
    let x = media.maxX + 14
    text(titleText, .systemFont(ofSize: 15, weight: .semibold), .labelColor, x, box.midY - 11)
    if let icon { draw(icon, NSRect(x: x, y: box.midY + 6, width: 14, height: 14)) }
    text(domain, .systemFont(ofSize: 12), .secondaryLabelColor, x + (icon == nil ? 0 : 19), box.midY + 13)
    NSColor.separatorColor.setStroke()
    shape.lineWidth = 1.5
    shape.stroke()
  }
}
