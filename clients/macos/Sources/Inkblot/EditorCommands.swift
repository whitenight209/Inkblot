import SwiftUI

struct EditorCommand {
  let title: String
  let icon: String
  let search: String
  var marker: String?
  var kind: InsertKind?
  var conversion: String?
  var action: String?
  static var turns: [EditorCommand] {
    ([EditorCommand(title: "본문", icon: "text.alignleft", search: "body", marker: "")]
      + all.filter { $0.marker != nil && $0.marker != "table" }).map {
        EditorCommand(
          title: "변환 · " + $0.title, icon: $0.icon, search: $0.search, conversion: $0.marker)
      }
  }
  static func matching(_ text: String) -> [EditorCommand] {
    let q = text.lowercased()
    let choices = q.hasPrefix("turn ") ? turns : all
    let query = q.hasPrefix("turn ") ? String(q.dropFirst(5)) : q
    let hits = choices.filter {
      query.isEmpty || ($0.search + " " + $0.title).lowercased().contains(query)
    }
    return hits.filter { $0.search.lowercased().hasPrefix(query) }
      + hits.filter { !$0.search.lowercased().hasPrefix(query) }
  }
  static let all: [EditorCommand] =
    (1...6).map { n in
      EditorCommand(
        title: "제목 \(n)", icon: "textformat.size", search: "h\(n) heading \(n)",
        marker: String(repeating: "#", count: n) + " ")
    } + [
      .init(
        title: "체크리스트", icon: "checklist", search: "check checklist task 할 일", marker: "- [ ] "),
      .init(title: "글머리 목록", icon: "list.bullet", search: "bullet list", marker: "* "),
      .init(title: "번호 목록", icon: "list.number", search: "number list", marker: "1. "),
      .init(title: "인용", icon: "text.quote", search: "quote", marker: "> "),
      .init(
        title: "위 문단 변환…", icon: "arrow.triangle.2.circlepath", search: "turn convert 바꾸기 전환",
        action: "turn"),
      .init(
        title: "위 블록 복제", icon: "plus.square.on.square", search: "duplicate copy 복사",
        action: "duplicate"),
      .init(title: "Markdown 표", icon: "tablecells", search: "table", marker: "table"),
    ]
    + InsertKind.allCases.map {
      EditorCommand(
        title: $0.rawValue, icon: $0.symbol,
        search: String(describing: $0) + " " + $0.aliases, kind: $0)
    }
}

private final class CommandPanel: NSVisualEffectView {
  weak var editor: RichView?
  override func scrollWheel(with event: NSEvent) {
    guard let editor, !editor.commandList.isEmpty, event.scrollingDeltaY != 0 else {
      super.scrollWheel(with: event)
      return
    }
    editor.highlighted = max(
      0,
      min(editor.commandList.count - 1, editor.highlighted + (event.scrollingDeltaY < 0 ? 1 : -1)))
    editor.drawCommands()
  }
}
extension RichView {
  func hideTools() {
    floating?.removeFromSuperview()
    floating = nil
    commandList = []
    highlighted = 0
  }
  func refreshCommands() {
    guard selectedRange().length == 0, !hasMarkedText() else { return }
    let row = document.rows[document.index(selectedRange().location)]
    guard !row.literal, row.prefix.isEmpty, row.source.hasPrefix("/"),
      row.end == selectedRange().location, row.source == row.content.string
    else { return }
    let query = String(row.source.dropFirst()).lowercased()
    commandList = EditorCommand.matching(query)
    highlighted = 0
    drawCommands()
  }
  private func panel(width: CGFloat, height: CGFloat, above: Bool) -> NSVisualEffectView? {
    guard let window else { return nil }
    floating?.removeFromSuperview()
    let anchor = firstRect(
      forCharacterRange: NSRange(location: selectedRange().location, length: 0), actualRange: nil)
    let rect = convert(window.convertFromScreen(anchor), from: nil)
    let area = visibleRect.insetBy(dx: 5, dy: 5)
    let bottom = rect.maxY + 5
    let top = rect.minY - 5 - height
    let pos = (above && top >= area.minY) || bottom + height > area.maxY ? top : bottom
    let box = CommandPanel(
      frame: NSRect(
        x: max(area.minX, min(area.maxX - width, rect.minX)),
        y: max(area.minY, min(area.maxY - height, pos)), width: width, height: height))
    box.editor = self
    box.material = .popover
    box.blendingMode = .withinWindow
    box.state = .active
    box.wantsLayer = true
    box.layer?.cornerRadius = 10
    box.layer?.borderColor = NSColor.separatorColor.cgColor
    box.layer?.borderWidth = 1
    addSubview(box)
    floating = box
    return box
  }
  func drawCommands() {
    let count = min(8, commandList.count)
    let height = CGFloat(count * 29 + 40)
    guard count > 0, let menu = panel(width: 244, height: height, above: false) else { return }
    let first = max(0, min(highlighted - count + 1, commandList.count - count))
    let label = NSTextField(
      labelWithString: "↑ ↓  선택   ↩ 적용   Esc 닫기   \(highlighted+1)/\(commandList.count)")
    label.font = .systemFont(ofSize: 11, weight: .medium)
    label.textColor = .secondaryLabelColor
    label.frame = NSRect(x: 14, y: height - 26, width: 218, height: 16)
    menu.addSubview(label)
    for j in 0..<count {
      let i = first + j
      let command = commandList[i]
      let b = NSButton(
        title: "  " + command.title
          + (command.conversion == nil
            ? "   /" + String(command.search.split(separator: " ").first ?? "") : ""),
        image: NSImage(systemSymbolName: command.icon, accessibilityDescription: nil) ?? NSImage(),
        target: self, action: #selector(commandClick(_:)))
      b.tag = i
      b.alignment = .left
      b.refusesFirstResponder = true
      b.isBordered = false
      b.imagePosition = .imageLeft
      b.frame = NSRect(x: 9, y: height - 60 - CGFloat(j) * 29, width: 226, height: 28)
      b.wantsLayer = true
      b.layer?.cornerRadius = 6
      if i == highlighted {
        b.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.25).cgColor
      }
      menu.addSubview(b)
    }
  }
  @objc private func commandClick(_ sender: NSButton) { runCommand(sender.tag) }
  func runCommand(_ i: Int) {
    guard commandList.indices.contains(i) else { return }
    let command = commandList[i]
    hideTools()
    let index = document.index(selectedRange().location)
    let row = document.rows[index]
    guard row.source.hasPrefix("/"), row.end == selectedRange().location else { return }
    if command.action != nil || command.conversion != nil {
      guard
        let previous = document.rows[..<index].lastIndex(where: {
          !$0.source.trimmingCharacters(in: .whitespaces).isEmpty
        })
      else {
        let alert = NSAlert()
        alert.messageText = "위에 있는 블록이 필요합니다"
        alert.informativeText = "글이나 블록 아래에 빈 줄을 만든 다음 다시 실행하세요."
        if let window { alert.beginSheetModal(for: window) }
        return
      }
      let target = document.rows[previous]
      if command.action == "turn" {
        guard !target.literal && target.table == nil else {
          unsupported?()
          return
        }
        commandList = EditorCommand.turns
        drawCommands()
        return
      }
      var values = document.rows.map(\.source)
      if let prefix = command.conversion {
        guard !target.literal && target.table == nil else {
          unsupported?()
          return
        }
        values[previous] = prefix + target.source.dropFirst(target.prefix.count)
        values[index] = ""
      } else {
        guard !target.literal || target.embed != nil else {
          unsupported?()
          return
        }
        let separate = target.table?.kind == .table && previous + 1 == index
        values.replaceSubrange(
          index...index, with: separate ? ["", target.source, ""] : [target.source, ""])
      }
      let next = RichDocument(values.joined(separator: "\n"))
      guard next.rows.indices.contains(index), next.rows[index].source == values[index],
        next.rows[previous].source == values[previous]
      else {
        unsupported?()
        return
      }
      let cursor = index + (values[index].isEmpty && command.action == "duplicate" ? 1 : 0)
      guard next.rows.indices.contains(cursor) else { return }
      commit(next.source, NSRange(location: next.rows[cursor].end, length: 0), projection: next)
      return
    }
    if let kind = command.kind {
      insertBlock(kind, slash: true)
      return
    }
    if let marker = command.marker {
      let table = marker == "table"
      let values = table ? ["| 항목 | 내용 |\n| --- | --- |\n| A | B |", ""] : [marker]
      let raw = document.replacing(index...index, with: values)
      let next = RichDocument(raw)
      guard next.rows.indices.contains(index) else { return }
      commit(raw, NSRange(location: next.rows[index].bodyStart, length: 0), projection: next)
      if let block = next.rows[index].table { openTable?(block) }
    }
  }
  static let tools: [(Style, String)] = [
    (.bold, "bold"), (.italic, "italic"), (.underline, "underline"), (.strike, "strikethrough"),
    (.highlight, "highlighter"), (.code, "chevron.left.forwardslash.chevron.right"),
    (.link, "link"),
  ]
  func showSelectionTools() {
    let range = selectedRange()
    guard range.length > 0, !hasMarkedText(),
      document.index(range.location) == document.index(NSMaxRange(range) - 1),
      !document.rows[document.index(range.location)].literal,
      let bar = panel(width: 236, height: 38, above: true)
    else { return }
    for (i, tool) in Self.tools.enumerated() {
      let b = NSButton(
        image: NSImage(systemSymbolName: tool.1, accessibilityDescription: tool.0.rawValue)
          ?? NSImage(), target: self, action: #selector(toolClick(_:)))
      b.refusesFirstResponder = true
      b.isBordered = false
      b.toolTip = tool.0.rawValue
      b.tag = i
      b.contentTintColor = active(tool.0) ? .systemOrange : .labelColor
      b.frame = NSRect(x: 6 + 32 * i, y: 4, width: 31, height: 30)
      bar.addSubview(b)
    }
  }
  @objc private func toolClick(_ sender: NSButton) {
    hideTools()
    apply(Self.tools[sender.tag].0)
  }
}
