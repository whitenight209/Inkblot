import AppKit

struct MarkdownTable {
  var cells: [[String]]
  var separators: [String]
  static func split(_ line: String) -> [String] {
    var s = line.trimmingCharacters(in: .whitespaces)
    if s.first == "|" { s.removeFirst() }
    var parts = [String]()
    var field = ""
    var escaped = false
    for c in s {
      if escaped {
        if c != "|" && c != "\\" { field.append("\\") }
        field.append(c)
        escaped = false
      } else if c == "\\" {
        escaped = true
      } else if c == "|" {
        parts.append(field.trimmingCharacters(in: .whitespaces))
        field = ""
      } else {
        field.append(c)
      }
    }
    if escaped { field.append("\\") }
    if !field.isEmpty || parts.isEmpty || !s.hasSuffix("|") {
      parts.append(field.trimmingCharacters(in: .whitespaces))
    }
    return parts
  }
  init(_ block: Block, separator: String = "") {
    let rows = block.source.components(separatedBy: "\n").map(Self.split)
    let width = rows.map(\.count).max() ?? 1
    cells = rows.map { $0 + Array(repeating: "", count: width - $0.count) }
    let alignment = Self.split(separator)
    separators = (0..<width).map { i in
      alignment.indices.contains(i) && alignment[i].contains("---") ? alignment[i] : "---"
    }
  }
  var source: String {
    var rows = cells
    rows.insert(separators, at: 1)
    return rows.map { row in
      "| "
        + row.map {
          $0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\n", with: " ")
        }.joined(separator: " | ") + " |"
    }.joined(separator: "\n")
  }
  mutating func addRow(_ i: Int) {
    cells.insert(Array(repeating: "", count: separators.count), at: i + 1)
  }
  mutating func removeRow(_ i: Int) {
    if i > 0 && cells.indices.contains(i) { cells.remove(at: i) }
  }
  mutating func addColumn(_ i: Int) {
    separators.insert("---", at: i + 1)
    for r in cells.indices { cells[r].insert("", at: i + 1) }
  }
  mutating func removeColumn(_ i: Int) {
    guard separators.count > 1, separators.indices.contains(i) else { return }
    separators.remove(at: i)
    for r in cells.indices { cells[r].remove(at: i) }
  }
  func replacing(_ block: Block, in text: String) -> String? {
    guard
      Block.parse(text).contains(where: {
        $0.id == block.id && $0.kind == .table && $0.source == block.source
      })
    else { return nil }
    var lines = text.components(separatedBy: "\n")
    let end = block.id + block.source.components(separatedBy: "\n").count + 1
    // Opening and applying an unmodified table must not normalize its original Markdown.
    let original = MarkdownTable(block, separator: lines[block.id + 1])
    if original.cells == cells && original.separators == separators { return text }
    lines.replaceSubrange(block.id..<end, with: [source])
    return lines.joined(separator: "\n")
  }
}
final class TableEditor: FormPanel {
  let text: ValueLink<String>
  let block: Block
  var table: MarkdownTable
  let cells = FlippedView()
  var fields = [[NSTextField]]()
  init(text: ValueLink<String>, block: Block, table: MarkdownTable) {
    self.text = text
    self.block = block
    self.table = table
    super.init("표 편집", 610)
    row([
      ClickButton("행 추가") { [weak self] in self?.change { $0.addRow($0.cells.count - 1) } },
      ClickButton("열 추가") { [weak self] in self?.change { $0.addColumn($0.separators.count - 1) } },
    ])
    add(cells.scroller(), 260)
    reload()
    accept.handler = { [weak self] in
      guard let self else { return }
      sync()
      guard let value = self.table.replacing(block, in: text.wrappedValue) else {
        problem = "표가 변경되었습니다. 다시 열어 주세요."
        return
      }
      text.wrappedValue = value
      dismiss()
    }
    finish()
  }
  func sync() { table.cells = fields.map { $0.map { $0.stringValue } } }
  func change(_ change: (inout MarkdownTable) -> Void) {
    sync()
    change(&table)
    reload()
  }
  func reload() {
    cells.subviews.forEach { $0.removeFromSuperview() }
    cells.setFrameSize(
      NSSize(width: 80 + table.separators.count * 140, height: 34 + table.cells.count * 32))
    func menu(_ i: Int, _ isRow: Bool) {
      let b = Choice([(isRow ? "행 " : "열 ") + String(i + 1), "추가", "삭제"])
      b.frame =
        isRow
        ? NSRect(x: 0, y: 32 + i * 32, width: 78, height: 26)
        : NSRect(x: 80 + i * 140, y: 0, width: 138, height: 26)
      b.change = { [weak self] action in
        self?.change { t in
          if action == 1 { if isRow { t.addRow(i) } else { t.addColumn(i) } }
          if action == 2 { if isRow { t.removeRow(i) } else { t.removeColumn(i) } }
        }
      }
      cells.addSubview(b)
    }
    for c in table.separators.indices { menu(c, false) }
    fields = table.cells.indices.map { r in
      menu(r, true)
      return table.separators.indices.map { c in
        let f = NSTextField(string: table.cells[r][c])
        f.frame = NSRect(x: 80 + c * 140, y: 32 + r * 32, width: 136, height: 26)
        f.setAccessibilityLabel(String(r + 1) + "행 " + String(c + 1) + "열")
        if r == 0 { f.font = .boldSystemFont(ofSize: 13) }
        cells.addSubview(f)
        return f
      }
    }
  }
}
