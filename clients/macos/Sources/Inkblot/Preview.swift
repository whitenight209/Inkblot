import AppKit

struct Block: Identifiable {
  let id: Int
  let source: String
  enum Kind { case text, code, table, embed }
  let kind: Kind
  var language: String = "text"
  static func parse(_ body: String) -> [Block] {
    parseLines(body.components(separatedBy: "\n"))
  }
  static func parseLines(_ lines: [String], cancellable: Bool = false) -> [Block] {
    var result = [Block]()
    var i = 0
    while i < lines.count {
      if cancellable && Task.isCancelled { return [] }
      let start = i
      let line = lines[i]
      i += 1
      let trim = line.drop(while: { $0 == " " })
      let fence = String(trim.prefix(while: { $0 == trim.first && ($0 == "`" || $0 == "~") }))
      if fence.count >= 3 {
        let first = i
        while i < lines.count {
          let rest = lines[i].drop(while: { $0 == " " })
          if rest.hasPrefix(fence)
            && rest.dropFirst(fence.count).allSatisfy({ $0 == fence.first || $0.isWhitespace })
          {
            break
          }
          i += 1
        }
        if i < lines.count, line.hasSuffix(" inkblot"),
          Embed.parseCode(lines[start...i].joined(separator: "\n")) != nil
        {
          result.append(
            Block(id: start, source: lines[start...i].joined(separator: "\n"), kind: .embed))
        } else {
          result.append(
            Block(
              id: start, source: lines[first..<i].joined(separator: "\n"), kind: .code,
              language: String(
                trim.dropFirst(fence.count).split(whereSeparator: { $0.isWhitespace }).first
                  ?? "text"
              ).lowercased()))
        }
        i += 1
      } else if Embed.parse(line) != nil {
        result.append(Block(id: start, source: line, kind: .embed))
      } else if line.contains("|"), i < lines.count, lines[i].contains("---"),
        lines[i].contains("|"), lines[i].allSatisfy({ " -:|".contains($0) })
      {
        i += 1
        var rows = [line]
        while i < lines.count && lines[i].contains("|") && Embed.parse(lines[i]) == nil {
          rows.append(lines[i])
          i += 1
        }
        result.append(Block(id: start, source: rows.joined(separator: "\n"), kind: .table))
      } else {
        result.append(Block(id: start, source: line, kind: .text))
      }
    }
    return result
  }
}
enum InlineText {
  static func parse(_ line: String, size: CGFloat, bold: Bool = false, muted: Bool = false)
    -> NSAttributedString
  {
    let result = NSMutableAttributedString()
    func append(_ source: Substring, _ extra: [NSAttributedString.Key: Any] = [:]) {
      let parsed =
        (try? AttributedString(
          markdown: String(source),
          options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
        ?? AttributedString(String(source))
      for run in parsed.runs {
        let intent = run.inlinePresentationIntent ?? []
        let weight: NSFont.Weight = bold || intent.contains(.stronglyEmphasized) ? .bold : .regular
        var font =
          intent.contains(.code)
          ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
          : NSFont.systemFont(ofSize: size, weight: weight)
        if intent.contains(.emphasized) {
          font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        var attrs = extra
        attrs[.font] = font
        attrs[.foregroundColor] = muted ? NSColor.secondaryLabelColor : NSColor.labelColor
        if intent.contains(.strikethrough) { attrs[.strikethroughStyle] = 1 }
        if let url = run.link, ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "")
        {
          attrs[.link] = url
          attrs[.foregroundColor] = NSColor.linkColor
        }
        result.append(
          NSAttributedString(string: String(parsed[run.range].characters), attributes: attrs))
      }
    }
    var rest = line[...]
    while let m = rest.firstMatch(of: /<u>(.+?)<\/u>|==(.+?)==/) {
      append(rest[..<m.range.lowerBound])
      append(
        m.1 ?? m.2 ?? "",
        m.1 != nil
          ? [.underlineStyle: 1] : [.backgroundColor: NSColor.systemYellow.withAlphaComponent(0.45)]
      )
      rest = rest[m.range.upperBound...]
    }
    append(rest)
    return result
  }
}
final class Preview: NSScrollView {
  let page = FlippedView()
  var loading: Task<Void, Never>?
  var progress: OpeningIndicator?
  var rows: [(Int, NSView, CGFloat)] = []
  var width: CGFloat = 0
  var editTable: ((Block) -> Void)?
  var currentSource = ""
  override init(frame: NSRect) {
    super.init(frame: frame)
    hasVerticalScroller = true
    useSmallScrollers()
    autohidesScrollers = true
    documentView = page
    let indicator = OpeningIndicator(frame: bounds, preview: true)
    progress = indicator
    addSubview(indicator)
  }
  required init?(coder: NSCoder) { nil }
  override func viewWillMove(toWindow window: NSWindow?) {
    if window == nil {
      loading?.cancel()
      progress?.cancel()
    }
    super.viewWillMove(toWindow: window)
  }
  func open(_ text: ValueLink<String>, size: CGFloat, locked: Bool) {
    loading?.cancel()
    let source = text.wrappedValue
    currentSource = source
    let start: () -> Void = { [weak self] in
      self?.loading = Task { [weak self] in
        if self?.progress == nil { try? await Task.sleep(for: .milliseconds(55)) }
        guard !Task.isCancelled, let prepared = await DocumentWork.run({ PreparedPreview(source) }),
          !Task.isCancelled, let self
        else { return }
        progress?.cancel()
        progress = nil
        let offset = contentView.bounds.origin
        page.subviews.forEach { $0.removeFromSuperview() }
        rows.removeAll()
        var paragraph = NSMutableAttributedString()
        var first = 0
        @MainActor func push(_ id: Int, _ v: NSView, _ height: CGFloat = 0) {
          rows.append((id, v, height))
          page.addSubview(v)
        }
        @MainActor func flush() {
          if paragraph.length == 0 { return }
          let label = NSTextField(wrappingLabelWithString: "")
          label.isSelectable = true
          label.attributedStringValue = paragraph
          label.allowsEditingTextAttributes = true
          push(first, label)
          paragraph = NSMutableAttributedString()
        }
        for (index, b) in prepared.blocks.enumerated() {
          if index % 128 == 127 {
            flush()
            reflow()
            await Task.yield()
            if Task.isCancelled { return }
          }
          let s = b.source
          if b.kind != .text { flush() }
          switch b.kind {
          case .code:
            let input = BlockInput(text: .constant(s), language: b.language, readOnly: true)
            push(
              b.id, input.makeView(input.makeCoordinator()),
              min(320, CGFloat(1 + s.filter { $0 == "\n" }.count) * 21 + 22))
          case .embed:
            guard let item = Embed.parse(s) else { continue }
            let card = CardView(
              rootView: EmbedCard(
                item: item, outline: prepared.outline,
                jump: { [weak self] id in
                  if let v = self?.rows.first(where: { $0.0 == id })?.1 {
                    self?.page.scroll(NSPoint(x: 0, y: v.frame.minY))
                  }
                },
                disclose: { [weak self] value in
                  guard let self, let i = self.rows.firstIndex(where: { $0.0 == b.id }) else {
                    return
                  }
                  self.rows[i].2 = item.displayHeight(expanded: value)
                  self.reflow()
                }))
            push(b.id, card, item.displayHeight(expanded: false))
            #if DEBUG
              if locked {
                PublicationProbe.mounted.insert(item.kind)
                if item.kind == .video { PublicationProbe.video = card.rootView.playback }
              }
            #endif
          case .table:
            if !locked {
              push(
                b.id,
                ClickButton("표 편집") { [weak self] in
                  if text.wrappedValue == source { self?.editTable?(b) }
                }, 26)
            }
            let cells = MarkdownTable(b).cells
            let grid = FlippedView(
              frame: NSRect(
                x: 0, y: 0, width: 160 * (cells.first?.count ?? 1), height: cells.count * 36))
            for (r, row) in cells.enumerated() {
              for (c, value) in row.enumerated() {
                let f = NSTextField(labelWithString: "")
                f.isSelectable = true
                f.allowsEditingTextAttributes = true
                f.attributedStringValue = InlineText.parse(value, size: size, bold: r == 0)
                f.frame = NSRect(x: c * 160, y: r * 36, width: 160, height: 36)
                f.isBordered = true
                f.toolTip = value
                grid.addSubview(f)
              }
            }
            push(b.id, grid.scroller(), min(360, grid.frame.height + 15))
            #if DEBUG
              if locked { PublicationProbe.table = true }
            #endif
          case .text:
            if let m = s.firstMatch(of: /^\s*[-*+] \[([ xX])\] ?(.*)$/) {
              flush()
              let done = m.1 != " "
              let check = ClickButton(
                done ? "완료 취소" : "완료", icon: done ? "checkmark.circle.fill" : "circle"
              ) {
                if !locked && text.wrappedValue == source {
                  text.wrappedValue = Markdown.toggled(source, index: b.id)
                }
              }
              check.isBordered = false
              check.isEnabled = !locked
              let label = NSTextField(wrappingLabelWithString: "")
              label.isSelectable = true
              label.allowsEditingTextAttributes = true
              label.attributedStringValue = InlineText.parse(String(m.2), size: size, muted: done)
              push(b.id, NSStackView(views: [check, label]))
              #if DEBUG
                if locked { PublicationProbe.checklist = true }
              #endif
            } else if s == "---" {
              flush()
              let line = NSBox()
              line.boxType = .separator
              push(b.id, line, 3)
            } else {
              var string = s
              var point = size
              var heading = false
              if let m = s.firstMatch(of: /^(#{1,6}) (.*)$/) {
                flush()
                string = String(m.2)
                point += Heading.sizes[m.1.count - 1]
                heading = true
              } else if s.hasPrefix("> ") {
                string = "┃  " + s.dropFirst(2)
              } else if s.hasPrefix("- ") || s.hasPrefix("* ") || s.hasPrefix("+ ") {
                string = "•  " + s.dropFirst(2)
              } else if b.id == 0 && s.first?.isLetter == true {
                point += 10
                heading = true
              }
              if paragraph.length == 0 {
                first = b.id
              } else {
                paragraph.append(NSAttributedString(string: "\n"))
              }
              paragraph.append(
                InlineText.parse(
                  string.isEmpty ? " " : string, size: point, bold: heading,
                  muted: s.hasPrefix("> ")))
              if heading { flush() }
            }
          }
        }
        flush()
        reflow()
        page.scroll(offset)
      }
    }
    if let progress { progress.afterDisplay(start) } else { start() }
  }
  override func layout() {
    super.layout()
    if width != contentSize.width { reflow() }
  }
  func reflow() {
    width = contentSize.width
    let available = max(1, width - 44)
    var y: CGFloat = 12
    for (_, v, h) in rows {
      var height = h
      if h == 0 {
        let field = (v as? NSTextField) ?? (v.subviews.last as? NSTextField)
        let maxWidth = max(1, available - (v is NSTextField ? 4 : 44))
        field?.preferredMaxLayoutWidth = maxWidth
        height = max(
          24,
          ceil(
            field?.attributedStringValue.boundingRect(
              with: NSSize(width: maxWidth, height: CGFloat.greatestFiniteMagnitude),
              options: [.usesLineFragmentOrigin, .usesFontLeading]
            ).height ?? 22) + 4)
      }
      v.frame = NSRect(x: 22, y: y, width: available, height: height)
      y += height + 6
    }
    page.setFrameSize(NSSize(width: width, height: y + 10))
  }
}
