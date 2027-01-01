import AppKit
import WebKit

@MainActor final class LinkBar: NSVisualEffectView {
  enum Action { case display(LinkDisplay), open, copy, remove, play, refresh }
  let modes = NSSegmentedControl()
  private(set) var actions = [ClickButton]()
  let link: EditorLink
  let perform: (Action) -> Void

  init(_ link: EditorLink, editable: Bool, perform: @escaping (Action) -> Void) {
    self.link = link
    self.perform = perform
    super.init(frame: .zero)
    material = .popover
    blendingMode = .withinWindow
    state = .active
    wantsLayer = true
    layer?.cornerRadius = 12
    layer?.borderWidth = 0.5
    layer?.borderColor = NSColor.separatorColor.cgColor
    var x: CGFloat = 6
    if editable {
      modes.segmentCount = LinkDisplay.allCases.count
      modes.trackingMode = .selectOne
      modes.segmentStyle = .rounded
      modes.refusesFirstResponder = true
      modes.target = self
      modes.action = #selector(change)
      modes.setAccessibilityLabel("링크 표시 방식")
      for (i, mode) in LinkDisplay.allCases.enumerated() {
        modes.setLabel(mode.label, forSegment: i)
        modes.setEnabled(mode != .card || !link.table, forSegment: i)
        if link.display == mode { modes.selectedSegment = i }
      }
      modes.sizeToFit()
      modes.frame.origin = NSPoint(x: x, y: floor((38 - modes.frame.height) / 2))
      x = modes.frame.maxX + 4
      addSubview(modes)
    }
    func add(_ label: String, _ symbol: String, _ action: Action) {
      let button = ClickButton(label, icon: symbol) { perform(action) }
      button.bezelStyle = .accessoryBarAction
      button.showsBorderOnlyWhileMouseInside = true
      button.refusesFirstResponder = true
      button.frame = NSRect(x: x, y: 5, width: 28, height: 28)
      actions.append(button)
      addSubview(button)
      x += 28
    }
    if link.youtube { add("YouTube 재생", "play.fill", .play) }
    add("브라우저에서 열기", "arrow.up.right.square", .open)
    add("링크 복사", "doc.on.doc", .copy)
    if link.display != .url { add("미리보기 새로고침", "arrow.clockwise", .refresh) }
    if editable { add("링크 삭제", "trash", .remove) }
    setFrameSize(NSSize(width: x + 6, height: 38))
  }
  @objc private func change() {
    guard LinkDisplay.allCases.indices.contains(modes.selectedSegment) else { return }
    perform(.display(LinkDisplay.allCases[modes.selectedSegment]))
  }
  required init?(coder: NSCoder) { nil }
}

@MainActor final class LinkPlayer: NSObject, NSPopoverDelegate {
  let web: WKWebView
  let popover = NSPopover()
  var onClose: (() -> Void)?
  init?(url: URL, anchor: NSRect, editor: NSView) {
    guard let request = Embed(kind: .youtube, title: "YouTube", address: url.absoluteString).playerRequest else { return nil }
    web = TubePlayer(request: request).makeView()
    super.init()
    let width = min(592, max(320, (editor.window?.screen?.visibleFrame.width ?? 700) - 64))
    let height = max(200, ceil(width * 9 / 16))
    let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height + 38))
    web.frame = NSRect(x: 0, y: 0, width: width, height: height)
    view.addSubview(web)
    let label = NSTextField(labelWithString: "YouTube")
    label.font = .systemFont(ofSize: 13, weight: .semibold)
    label.frame = NSRect(x: 14, y: height + 10, width: 100, height: 18)
    view.addSubview(label)
    let open = ClickButton("YouTube에서 열기", icon: "arrow.up.right.square") { NSWorkspace.shared.open(url) }
    let close = ClickButton("재생 닫기", icon: "xmark.circle.fill") { [weak self] in self?.stop() }
    for (i, button) in [close, open].enumerated() {
      button.isBordered = false
      button.frame = NSRect(x: width - 38 - CGFloat(i) * 32, y: height + 5, width: 28, height: 28)
      view.addSubview(button)
    }
    popover.behavior = .transient
    popover.animates = false
    let controller = NSViewController()
    controller.view = view
    popover.contentViewController = controller
    popover.delegate = self
    popover.show(relativeTo: anchor, of: editor, preferredEdge: .maxY)
  }
  func popoverDidClose(_ notification: Notification) {
    TubePlayer.dismantleNSView(web, coordinator: ())
    onClose?()
  }
  func stop() {
    if popover.isShown { popover.close() }
    else { TubePlayer.dismantleNSView(web, coordinator: ()) }
  }
}
