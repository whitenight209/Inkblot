import SwiftUI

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
struct TableEditor: View {
  @Binding var text: String
  let block: Block
  @State var table: MarkdownTable
  @Environment(\.dismiss) var dismiss
  @State var conflict = false
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("표 편집").font(.title2.bold())
        Spacer()
        Button("행 추가", systemImage: "plus") { table.addRow(table.cells.count - 1) }
        Button("열 추가", systemImage: "plus") { table.addColumn(table.separators.count - 1) }
      }
      ScrollView([.horizontal, .vertical]) {
        Grid(horizontalSpacing: 4, verticalSpacing: 5) {
          GridRow {
            Color.clear.frame(width: 34, height: 24)
            ForEach(table.separators.indices, id: \.self) { c in
              Menu("열 \(c+1)") {
                Button("오른쪽에 열 추가") { table.addColumn(c) }
                Button("열 삭제", role: .destructive) { table.removeColumn(c) }.disabled(
                  table.separators.count == 1)
              }.frame(width: 135)
            }
          }
          ForEach(table.cells.indices, id: \.self) { r in
            GridRow {
              Menu {
                Button("아래에 행 추가") { table.addRow(r) }
                Button("행 삭제", role: .destructive) { table.removeRow(r) }.disabled(r == 0)
              } label: {
                Text(r == 0 ? "제목" : "\(r)")
              }.frame(width: 60)
              ForEach(table.separators.indices, id: \.self) { c in
                TextField(
                  "",
                  text: Binding(
                    get: {
                      guard table.cells.indices.contains(r), table.separators.indices.contains(c)
                      else { return "" }
                      return table.cells[r][c]
                    },
                    set: { value in
                      if table.cells.indices.contains(r), table.separators.indices.contains(c) {
                        table.cells[r][c] = value
                      }
                    })
                ).fontWeight(r == 0 ? .bold : .regular).frame(width: 135).accessibilityLabel(
                  "\(r+1)행 \(c+1)열")
              }
            }
          }
        }.padding(6)
      }.background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
      HStack {
        if conflict { Text("표가 변경되었습니다. 다시 열어 주세요.").foregroundStyle(.red) }
        Spacer()
        Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("적용") {
          guard let result = table.replacing(block, in: text) else {
            conflict = true
            return
          }
          text = result
          dismiss()
        }.keyboardShortcut(.defaultAction)
      }
    }.padding(20).frame(width: 650, height: 395)
  }
}
