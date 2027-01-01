import AppKit

struct InsertChoice: Equatable {
  let action: String
  let name: String
  let detail: String
  let symbol: String
  var aliases = ""
  var target: UUID?

  init(_ action: String, _ name: String, _ detail: String, _ symbol: String, _ aliases: String = "", target: UUID? = nil) {
    self.action = action
    self.name = name
    self.detail = detail
    self.symbol = symbol
    self.aliases = aliases
    self.target = target
  }

  static let components = [
    InsertChoice("task", "To-do", "체크리스트", "checklist", "todo task check 할일 할 일"),
    InsertChoice("table", "Table", "표", "tablecells"),
    InsertChoice("codeBlock", "Code Block", "코드 블록", "curlybraces.square", "code 코드블록"),
    InsertChoice("inline", "Inline Code", "인라인 코드", "chevron.left.forwardslash.chevron.right", "inlinecode"),
    InsertChoice("title", "Heading 1", "제목", "textformat.size.larger", "h1 title 제목1"),
    InsertChoice("heading", "Heading 2", "머리말", "textformat.size", "h2 제목2"),
    InsertChoice("sub", "Heading 3", "부머리말", "textformat.size.smaller", "h3 제목3"),
    InsertChoice("bullet", "Bullet List", "글머리 목록", "list.bullet", "ul list"),
    InsertChoice("number", "Numbered List", "번호 목록", "list.number", "ol ordered"),
    InsertChoice("quote", "Quote", "인용문", "text.quote", "blockquote"),
    InsertChoice("paragraph", "Text", "본문", "text.alignleft", "body paragraph plain"),
    InsertChoice("mention", "Note", "메모 참조", "at", "reference link 링크")
  ]

  static func matching(_ query: String) -> [InsertChoice] {
    let q = query.lowercased()
    if q.isEmpty { return components }
    var prefix = [InsertChoice](), other = [InsertChoice]()
    for item in components {
      let keys = [item.name.lowercased(), item.detail] + item.aliases.split(separator: " ").map(String.init)
      if keys.contains(where: { $0.hasPrefix(q) }) { prefix.append(item) }
      else if keys.contains(where: { $0.contains(q) }) { other.append(item) }
    }
    return prefix + other
  }

  static func notes(_ query: String, in library: Library, excluding id: UUID?) -> [InsertChoice] {
    let folders = Dictionary(uniqueKeysWithValues: library.folders.map { ($0.id, $0.name) })
    return library.notes.filter { $0.deleted == nil && $0.id != id }
      .sorted { $0.updated > $1.updated }.compactMap { note in
        let title = note.title
        guard query.isEmpty || title.localizedCaseInsensitiveContains(query) else { return nil }
        return InsertChoice("reference", title, folders[note.folder] ?? "메모", "doc.text", target: note.id)
      }
  }
}

@MainActor final class InsertionMenu: NSVisualEffectView {
  enum Mode { case slash, plus, notes, tags }
  var mode: Mode
  var tagChoices = [String]()
  let start: Int
  var queryStart: Int
  var end: Int
  private(set) var items = [InsertChoice]()
  private(set) var index = 0
  var current: InsertChoice? { items.indices.contains(index) ? items[index] : nil }
  var pick: ((InsertChoice) -> Void)?
  var range: NSRange { NSRange(location: start, length: end - start) }
  override var isFlipped: Bool { true }

  init(_ mode: Mode, start: Int, end: Int) {
    self.mode = mode
    self.start = start
    self.end = end
    queryStart = end
    super.init(frame: .zero)
    material = .popover
    blendingMode = .withinWindow
    state = .active
    wantsLayer = true
    layer?.cornerRadius = 14
    layer?.borderColor = NSColor.separatorColor.cgColor
    layer?.borderWidth = 0.6
    setAccessibilityLabel(mode == .tags ? "태그" : mode == .notes ? "메모 참조" : "컴포넌트 삽입")
  }
  required init?(coder: NSCoder) { nil }
  private var capacity = 6

  func update(_ matches: [InsertChoice], end: Int, anchor: NSRect, visible: NSRect) {
    self.end = end
    items = matches
    index = 0
    let area = visible.insetBy(dx: 6, dy: 6)
    let below = area.maxY - anchor.maxY - 5
    let above = anchor.minY - area.minY - 5
    let needed = CGFloat(max(1, min(6, matches.count)) * 34 + 54)
    let down = below >= needed || below >= above
    capacity = Int(min(6, max(1, (max(below, above) - 54) / 34)))
    let height = CGFloat(max(1, min(capacity, items.count)) * 34 + 54)
    let width = min(294, max(180, area.width))
    frame = NSRect(x: max(area.minX, min(anchor.minX, area.maxX - width)),
                   y: down ? anchor.maxY + 5 : anchor.minY - 5 - height,
                   width: width, height: height)
    refresh()
  }

  func move(_ delta: Int) {
    guard !items.isEmpty else { return }
    index = (index + items.count + delta) % items.count
    refresh()
  }
  override func scrollWheel(with event: NSEvent) {
    if event.scrollingDeltaY != 0 { move(event.scrollingDeltaY < 0 ? 1 : -1) }
  }

  private func refresh() {
    subviews.forEach { $0.removeFromSuperview() }
    func label(_ title: String, _ rect: NSRect, _ size: CGFloat = 11) -> NSTextField {
      let field = NSTextField(labelWithString: title)
      field.font = .systemFont(ofSize: size, weight: .medium)
      field.textColor = .secondaryLabelColor
      field.lineBreakMode = .byTruncatingTail
      field.frame = rect
      addSubview(field)
      return field
    }
    let count = min(items.count, capacity)
    let offset = max(0, index - count + 1)
    let heading = mode == .tags ? "태그" : mode == .notes ? "메모 참조" : "컴포넌트 삽입"
    _ = label(heading, NSRect(x: 14, y: 7, width: 155, height: 17))
    let indicator = label(items.isEmpty ? "" : "\(index + 1) / \(items.count)",
                          NSRect(x: bounds.width - 98, y: 7, width: 84, height: 17))
    indicator.alignment = .right
    if items.isEmpty {
      _ = label("일치하는 항목이 없습니다", NSRect(x: 14, y: 33, width: bounds.width - 26, height: 20), 13)
    }
    for i in offset..<(offset + count) {
      let item = items[i]
      let row = NSRect(x: 6, y: 27 + CGFloat(i - offset) * 34, width: bounds.width - 12, height: 32)
      if i == index {
        let background = NSView(frame: row)
        background.wantsLayer = true
        background.layer?.cornerRadius = 8
        background.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.16).cgColor
        addSubview(background)
      }
      let icon = NSImageView(frame: NSRect(x: 15, y: row.minY + 7, width: 19, height: 18))
      icon.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
      icon.contentTintColor = i == index ? .controlAccentColor : .secondaryLabelColor
      addSubview(icon)
      let detailWidth = min(94, row.width * 0.36)
      let name = label(item.name, NSRect(x: 43, y: row.minY + 7, width: row.width - detailWidth - 51, height: 19), 13)
      name.textColor = .labelColor
      let detail = label(item.detail, NSRect(x: row.maxX - detailWidth - 9, y: row.minY + 8, width: detailWidth, height: 17))
      detail.alignment = .right
      let button = ClickButton("") { [weak self] in self?.pick?(item) }
      button.setAccessibilityLabel(item.name + " " + item.detail)
      button.isBordered = false
      button.refusesFirstResponder = true
      button.frame = row
      button.toolTip = item.name + " · " + item.detail
      addSubview(button)
    }
    _ = label("↑↓  이동     ↩  선택     esc  닫기", NSRect(x: 14, y: bounds.height - 21, width: bounds.width - 24, height: 16))
  }
}
