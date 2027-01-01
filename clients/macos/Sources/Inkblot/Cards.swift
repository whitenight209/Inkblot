import AVKit
import AppKit
import WebKit

final class Playback {
  var changed: (() -> Void)?
  var playing = false { didSet { if oldValue != playing { changed?() } } }
}
struct EmbedCard {
  let item: Embed
  var edit: (() -> Void)?
  var outline: [OutlineEntry] = []
  var jump: ((Int) -> Void)?
  var disclose: ((Bool) -> Void)?
  var playback = Playback()
}
enum DisclosureControl {
  final class Button: NSButton {
    var change: (() -> Void)?
    @objc func reveal() { change?() }
  }
}
final class CardView: FlippedView {
  let rootView: EmbedCard
  let header = NSStackView()
  let bodyBox = NSView()
  let disclosure = DisclosureControl.Button()
  let close = ClickButton("닫기") {}
  var expanded = false
  private var poster: Task<Void, Never>?
  init(rootView: EmbedCard) {
    self.rootView = rootView
    super.init(
      frame: NSRect(x: 0, y: 0, width: 460, height: rootView.item.displayHeight(expanded: false)))
    let item = rootView.item
    addSubview(header)
    addSubview(bodyBox)
    header.spacing = 7
    let tint: NSColor
    switch item.option {
    case "정보", "진행 중", "제안": tint = .systemBlue
    case "팁", "완료", "채택": tint = .systemGreen
    case "경고", "기각": tint = .systemRed
    case "검토 중": tint = .systemPurple
    default: tint = item.kind == .youtube ? .systemRed : .controlAccentColor
    }
    if item.kind == .divider {
      let line = RuleView()
      line.heightAnchor.constraint(equalToConstant: 2).isActive = true
      line.setAccessibilityLabel("구분선")
      header.addArrangedSubview(line)
      #if DEBUG
        line.mark("line")
      #endif
    } else {
      let icon = NSImageView(
        image: NSImage(
          systemSymbolName: item.kind.symbol, accessibilityDescription: item.kind.rawValue)
          ?? NSImage())
      icon.contentTintColor = tint
      header.addArrangedSubview(icon)
      if item.kind == .toggle {
        disclosure.target = disclosure
        disclosure.action = #selector(DisclosureControl.Button.reveal)
        disclosure.refusesFirstResponder = true
        disclosure.title = "펼치기"
        disclosure.controlSize = .small
        disclosure.change = { [weak self] in
          guard let self else { return }
          expanded.toggle()
          disclosure.title = expanded ? "접기" : "펼치기"
          needsLayout = true
          self.rootView.disclose?(expanded)
        }
        header.addArrangedSubview(disclosure)
      }
      if !item.option.isEmpty && ![.file, .image].contains(item.kind) {
        let tag = NSTextField(labelWithString: item.option)
        tag.textColor = tint
        tag.font = .boldSystemFont(ofSize: 12)
        header.addArrangedSubview(tag)
      }
      let title: NSView
      if let url = Embed.web(item.address) {
        let b = ClickButton(
          (item.title.isEmpty ? item.address : item.title) + " ↗  " + (url.host ?? "")
        ) { NSWorkspace.shared.open(url) }
        b.isBordered = false
        b.contentTintColor = .linkColor
        b.alignment = .left
        b.cell?.lineBreakMode = .byTruncatingTail
        title = b
      } else {
        let f = NSTextField(labelWithString: item.title)
        f.font = .boldSystemFont(ofSize: 13)
        f.lineBreakMode = .byTruncatingTail
        title = f
      }
      title.toolTip = item.address.isEmpty ? item.title : item.address
      title.setContentHuggingPriority(.init(1), for: .horizontal)
      title.setContentCompressionResistancePriority(.init(1), for: .horizontal)
      header.addArrangedSubview(title)
      if item.kind == .code {
        let b = ClickButton("복사") {}
        b.handler = { [weak b] in if item.copyCode(to: .general) { b?.title = "복사됨" } }
        header.addArrangedSubview(b)
      } else if item.kind == .page, let id = UUID(uuidString: item.address) {
        header.addArrangedSubview(ClickButton("열기") { post(id) })
      } else if [.file, .image].contains(item.kind) {
        if let url = AssetLibrary.resolve(item.address) {
          header.addArrangedSubview(
            ClickButton("저장…") {
              let p = NSSavePanel()
              p.nameFieldStringValue = (item.option as NSString).lastPathComponent
              if p.runModal() == .OK, let dest = p.url {
                do {
                  try Data(contentsOf: url, options: .mappedIfSafe).write(
                    to: dest, options: .atomic)
                } catch { NSApp.presentError(error) }
              }
            })
        } else {
          header.addArrangedSubview(NSTextField(labelWithString: "파일 없음"))
        }
      }
    }
    if [.video, .youtube].contains(item.kind) {
      header.addArrangedSubview(close)
      close.handler = { rootView.playback.playing = false }
      rootView.playback.changed = { [weak self] in self?.movie() }
      movie()
    } else if item.height > 70 {
      bodyBox.fill(content(item))
    }
    if let edit = rootView.edit {
      header.addArrangedSubview(ClickButton("편집 또는 제거", icon: "pencil", edit))
    }
    #if DEBUG
      mark(item.kind == .divider ? "ruleCard" : "otherCard")
    #endif
  }
  required init?(coder: NSCoder) { nil }
  override func layout() {
    super.layout()
    let height: CGFloat = bounds.height > 70 ? 40 : bounds.height
    header.frame = NSRect(x: 10, y: 0, width: max(1, bounds.width - 20), height: height)
    bodyBox.isHidden = bounds.height <= 70
    if !bodyBox.isHidden {
      bodyBox.frame = NSRect(
        x: 10, y: height, width: max(1, bounds.width - 20),
        height: max(1, bounds.height - height - 8))
    }
  }
  override func draw(_ rect: NSRect) {
    guard rootView.item.kind != .divider else { return }
    let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10)
    NSColor.textBackgroundColor.setFill()
    path.fill()
    NSColor.controlAccentColor.withAlphaComponent(0.055).setFill()
    path.fill()
    NSColor.separatorColor.setStroke()
    path.stroke()
  }
  func content(_ item: Embed) -> NSView {
    switch item.kind {
    case .code:
      let input = BlockInput(text: .constant(item.detail), language: item.option, readOnly: true)
      return input.makeView(input.makeCoordinator())
    case .grid: return GridCanvas(item.grid ?? ComplexGrid()).scroller()
    case .math: return Formula.view(item.detail).scroller()
    case .diagram:
      if let edges = FlowEdge.parse(item.detail), edges.count <= 100 {
        return FlowDiagram(graph: FlowLayout(edges)).scroller()
      }
      return NSTextField(labelWithString: "미지원 또는 100개 연결 초과 · 원문 표시\n" + item.detail).scroller()
    case .image:
      if let url = AssetLibrary.resolve(item.address), let image = NSImage(contentsOf: url) {
        let view = NSImageView(image: image)
        view.imageScaling = .scaleProportionallyUpOrDown
        return view
      }
      return NSView()
    case .toc:
      let list = FlippedView()
      var width: CGFloat = 280
      if rootView.outline.isEmpty {
        list.addSubview(NSTextField(labelWithString: "제목을 추가하면 목차가 표시됩니다."))
      }
      for (i, entry) in rootView.outline.enumerated() {
        let b = ClickButton(entry.title.isEmpty ? "제목 " + String(entry.level) : entry.title) {
          [weak self] in self?.rootView.jump?(entry.id)
        }
        b.isBordered = false
        b.contentTintColor = .linkColor
        b.sizeToFit()
        b.setFrameOrigin(NSPoint(x: 14 * (entry.level - 1), y: i * 24))
        list.addSubview(b)
        width = max(width, b.frame.maxX)
      }
      list.setFrameSize(NSSize(width: width, height: CGFloat(max(1, rootView.outline.count) * 24)))
      return list.scroller()
    default:
      let scroll = NSTextView.scrollableTextView()
      scroll.useSmallScrollers()
      let text = scroll.documentView as! NSTextView
      text.isEditable = false
      text.drawsBackground = false
      scroll.drawsBackground = false
      text.textStorage?.setAttributedString(InlineText.parse(item.detail, size: 14))
      return scroll
    }
  }
  func stop() {
    poster?.cancel()
    for v in bodyBox.subviews {
      if let p = v as? AVPlayerView { InlinePlayer.dismantleNSView(p, coordinator: ()) }
      if let web = v as? WKWebView { TubePlayer.dismantleNSView(web, coordinator: ()) }
    }
  }
  override func viewWillMove(toWindow window: NSWindow?) {
    if window == nil { stop() }
    super.viewWillMove(toWindow: window)
  }
  func movie() {
    stop()
    bodyBox.subviews.forEach { $0.removeFromSuperview() }
    bodyBox.wantsLayer = true
    bodyBox.layer?.backgroundColor = NSColor.black.cgColor
    let item = rootView.item
    close.isHidden = !rootView.playback.playing
    if rootView.playback.playing {
      if item.kind == .youtube, let request = item.playerRequest {
        bodyBox.fill(TubePlayer(request: request).makeView())
      } else if let url = ClipStore.resolve(item.address, in: ClipStore.folder) {
        bodyBox.fill(InlinePlayer(url: url).makeView())
      } else {
        let f = NSTextField(labelWithString: "동영상 파일을 찾지 못했습니다.")
        f.textColor = .white
        bodyBox.fill(f)
      }
      return
    }
    if item.kind == .video, let url = ClipStore.resolve(item.address, in: ClipStore.folder),
      url.isFileURL
    {
      let image = NSImageView()
      image.imageScaling = .scaleProportionallyUpOrDown
      image.alphaValue = 0.7
      bodyBox.fill(image)
      poster = Task { [weak image] in
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 800, height: 450)
        if let frame = try? await g.image(at: .zero).image, !Task.isCancelled {
          image?.image = NSImage(cgImage: frame, size: .zero)
        }
      }
    }
    let b = ClickButton(item.kind == .youtube ? "YouTube 재생" : "동영상 재생", icon: "play.circle.fill") {
      [weak self] in self?.rootView.playback.playing = true
    }
    b.isBordered = false
    b.contentTintColor = .white
    b.symbolConfiguration = .init(pointSize: 42, weight: .regular)
    bodyBox.fill(b)
  }
}
private final class RuleView: NSView {
  override func draw(_ dirtyRect: NSRect) {
    NSColor.secondaryLabelColor.setFill()
    bounds.fill()
  }
}
