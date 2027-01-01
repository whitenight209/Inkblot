import AppKit

@MainActor final class SelectionBar: NSView {
  private(set) var buttons: [String: NSButton] = [:]

  init(runs: [TreeRun], range: NSRange, perform: @escaping (String) -> Void) {
    super.init(frame: .zero)
    let content = NSView()
    let table = runs.contains { $0.style == "table" }
    let code = runs.contains { $0.style == "codeBlock" }
    let title = runs.contains { $0.style == "heading" && $0.value == "1" }
    var x: CGFloat = 8
    func divider() {
      let line = NSBox(frame: NSRect(x: x + 4, y: 12, width: 1, height: 18))
      line.boxType = .separator
      content.addSubview(line)
      x += 9
    }
    @discardableResult
    func add(_ action: String, _ label: String, _ symbol: String? = nil,
             width: CGFloat = 32, enabled: Bool = true, hint: String? = nil) -> ClickButton {
      let b = ClickButton(label, icon: symbol) { perform(action) }
      b.refusesFirstResponder = true
      b.bezelStyle = .accessoryBarAction
      b.showsBorderOnlyWhileMouseInside = true
      b.font = .systemFont(ofSize: 13, weight: .medium)
      b.image = b.image?.withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
      b.frame = NSRect(x: x, y: 5, width: width, height: 32)
      b.toolTip = hint ?? label
      b.isEnabled = enabled
      let active = runs.contains {
        $0.style == action && Int($0.start) <= range.location && Int($0.end) >= NSMaxRange(range)
      }
      b.contentTintColor = active ? .controlAccentColor : .labelColor
      if active {
        b.wantsLayer = true
        b.layer?.cornerRadius = 10
        b.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
      }
      content.addSubview(b)
      buttons[action] = b
      x += width
      return b
    }

    add(title || code ? "paragraph" : "title", title || code ? "본문" : "제목",
        width: 44, enabled: !table)
    let more = add("styles", "문단 서식", "chevron.down", width: 22, enabled: !table)
    more.handler = { [weak more] in
      guard let more else { return }
      let menu = NSMenu()
      for (name, action) in [("제목", "title"), ("머리말", "heading"), ("부머리말", "sub"), ("본문", "paragraph")] {
        menu.command(name) { perform(action) }
      }
      menu.popUp(positioning: nil, at: NSPoint(x: 0, y: more.bounds.height + 3), in: more)
    }
    divider()
    add("bold", "굵게", "bold", enabled: !code, hint: "굵게  ⌘B")
    add("italic", "기울임", "italic", enabled: !code, hint: "기울임  ⌘I")
    add("underline", "밑줄", "underline", enabled: !code, hint: "밑줄  ⌘U")
    add("strike", "취소선", "strikethrough", enabled: !code)
    add("highlight", "강조", "highlighter", enabled: !code)
    divider()
    add("code", "인라인 코드", "chevron.left.forwardslash.chevron.right",
        enabled: !code, hint: "인라인 코드  ⇧⌘C")
    add("codeBlock", "코드 블록", "curlybraces.square",
        enabled: !table, hint: "코드 블록  ⌥⇧⌘C · ⌘Return으로 나가기")
    setFrameSize(NSSize(width: x + 8, height: 42))
    content.frame = bounds
    content.autoresizingMask = [.width, .height]
    if #available(macOS 26.0, *) {
      let glass = NSGlassEffectView(frame: bounds)
      glass.cornerRadius = 21
      glass.contentView = content
      addSubview(glass)
    } else {
      let panel = NSVisualEffectView(frame: bounds)
      panel.material = .popover
      panel.blendingMode = .withinWindow
      panel.state = .active
      panel.wantsLayer = true
      panel.layer?.cornerRadius = 16
      panel.layer?.borderColor = NSColor.separatorColor.cgColor
      panel.layer?.borderWidth = 0.5
      panel.addSubview(content)
      addSubview(panel)
    }
  }

  required init?(coder: NSCoder) { nil }
}
