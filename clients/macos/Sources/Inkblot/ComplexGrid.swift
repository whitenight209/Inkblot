import SwiftUI

struct ComplexGrid: Codable, Equatable {
  struct Span: Codable, Equatable {
    var row: Int
    var col: Int
    var down: Int
    var across: Int
    func contains(_ r: Int, _ c: Int) -> Bool {
      r >= row && r < row + down && c >= col && c < col + across
    }
  }
  var cells = [["항목", "내용", "비고"], ["", "", ""], ["", "", ""]]
  var widths = [140, 220, 150]
  var spans: [Span] = []
  var header = true
  var valid: Bool {
    guard (1...100).contains(cells.count), (1...24).contains(widths.count),
      widths.allSatisfy({ (80...400).contains($0) }),
      cells.allSatisfy({ $0.count == widths.count }), spans.count <= cells.count * widths.count
    else { return false }
    var covered = Set<Int>()
    for span in spans {
      guard cells.indices.contains(span.row), widths.indices.contains(span.col),
        (1...(cells.count - span.row)).contains(span.down),
        (1...(widths.count - span.col)).contains(span.across)
      else { return false }
      for r in span.row..<span.row + span.down {
        for c in span.col..<span.col + span.across {
          if !covered.insert(r * widths.count + c).inserted { return false }
        }
      }
    }
    return true
  }
  func span(_ r: Int, _ c: Int) -> Span {
    spans.first { $0.contains(r, c) } ?? Span(row: r, col: c, down: 1, across: 1)
  }
  mutating func merge(_ s: Span) -> Bool {
    var next = self
    next.spans.removeAll { $0.contains(s.row, s.col) }
    if s.across > 1 || s.down > 1 { next.spans.append(s) }
    guard next.valid else { return false }
    self = next
    return true
  }
  mutating func add(row: Bool, at i: Int) {
    if row {
      cells.insert(Array(repeating: "", count: widths.count), at: i)
    } else {
      widths.insert(140, at: i)
      for r in cells.indices { cells[r].insert("", at: i) }
    }
    for k in spans.indices {
      let s = spans[k]
      if row {
        if i <= s.row { spans[k].row += 1 } else if i < s.row + s.down { spans[k].down += 1 }
      } else {
        if i <= s.col { spans[k].col += 1 } else if i < s.col + s.across { spans[k].across += 1 }
      }
    }
  }
  mutating func remove(row: Bool, at i: Int) {
    guard row ? cells.count > 1 : widths.count > 1 else { return }
    if row {
      cells.remove(at: i)
    } else {
      widths.remove(at: i)
      for r in cells.indices { cells[r].remove(at: i) }
    }
    spans = spans.compactMap { item in
      var s = item
      if row {
        if i < s.row { s.row -= 1 } else if i < s.row + s.down { s.down -= 1 }
      } else {
        if i < s.col { s.col -= 1 } else if i < s.col + s.across { s.across -= 1 }
      }
      return s.down * s.across > 1 ? s : nil
    }
  }
}

struct GridCanvas: View {
  let grid: ComplexGrid
  var selected: ComplexGrid.Span?
  var select: ((Int, Int) -> Void)?
  var body: some View {
    ZStack(alignment: .topLeading) {
      ForEach(grid.cells.indices, id: \.self) { r in
        ForEach(grid.widths.indices, id: \.self) { c in
          let s = grid.span(r, c)
          if s.row == r && s.col == c {
            let width = CGFloat(grid.widths[c..<(c + s.across)].reduce(0, +))
            Text(grid.cells[r][c]).lineLimit(2 * s.down).fontWeight(
              grid.header && r == 0 ? .bold : .regular
            )
            .padding(.horizontal, 8).frame(
              width: width, height: CGFloat(44 * s.down), alignment: .leading
            )
            .background(grid.header && r == 0 ? Color.secondary.opacity(0.13) : Color.clear)
            .border(
              selected == s ? Color.accentColor : Color.secondary.opacity(0.35),
              width: selected == s ? 2 : 0.5
            )
            .contentShape(Rectangle()).onTapGesture { select?(r, c) }
            .offset(x: CGFloat(grid.widths.prefix(c).reduce(0, +)), y: CGFloat(44 * r))
          }
        }
      }
    }.frame(
      width: CGFloat(grid.widths.reduce(0, +)), height: CGFloat(grid.cells.count * 44),
      alignment: .topLeading)
  }
}
struct GridControls: View {
  @Binding var grid: ComplexGrid
  @State var r = 0
  @State var c = 0
  @State var across = 1
  @State var down = 1
  @State var error = false
  func choose(_ row: Int, _ col: Int) {
    let s = grid.span(row, col)
    r = s.row
    c = s.col
    across = s.across
    down = s.down
    error = false
  }
  var body: some View {
    HStack {
      Button("행 추가") {
        grid.add(row: true, at: r + 1)
        choose(r, c)
      }.disabled(grid.cells.count >= 100)
      Button("열 추가") {
        grid.add(row: false, at: c + 1)
        choose(r, c)
      }.disabled(grid.widths.count >= 24)
      Button("행 삭제") {
        grid.remove(row: true, at: r)
        choose(0, 0)
      }.disabled(grid.cells.count == 1)
      Button("열 삭제") {
        grid.remove(row: false, at: c)
        choose(0, 0)
      }.disabled(grid.widths.count == 1)
      Spacer()
      Toggle("제목 행", isOn: $grid.header)
    }
    ScrollView([.vertical, .horizontal]) {
      GridCanvas(grid: grid, selected: grid.span(r, c), select: choose).padding(5)
    }.frame(height: 210)
    TextField(
      "선택한 셀의 내용", text: Binding(get: { grid.cells[r][c] }, set: { grid.cells[r][c] = $0 }),
      axis: .vertical
    ).lineLimit(1...4)
    HStack {
      Stepper("열 너비 \(grid.widths[c])", value: $grid.widths[c], in: 80...400, step: 10)
      Stepper("가로 \(across)", value: $across, in: 1...(grid.widths.count - c))
      Stepper("세로 \(down)", value: $down, in: 1...(grid.cells.count - r))
      Button("병합") { error = !grid.merge(.init(row: r, col: c, down: down, across: across)) }
        .disabled(across * down == 1)
      Button("분할") {
        _ = grid.merge(.init(row: r, col: c, down: 1, across: 1))
        choose(r, c)
      }
    }
    Text(error ? "다른 병합 셀과 겹칩니다. 먼저 분할하세요." : "셀을 선택한 후 내용을 편집하세요. 병합으로 가린 셀은 분할하면 다시 나타납니다.").font(
      .caption
    ).foregroundStyle(.secondary)
  }
}
