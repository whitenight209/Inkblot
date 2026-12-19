import AppKit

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

final class GridCanvas: FlippedView {
  var grid: ComplexGrid { didSet { resize() } }
  var selected: ComplexGrid.Span? { didSet { needsDisplay = true } }
  var select: ((Int, Int) -> Void)?
  init(_ grid: ComplexGrid) {
    self.grid = grid
    super.init(frame: .zero)
    resize()
  }
  required init?(coder: NSCoder) { nil }
  func resize() {
    setFrameSize(NSSize(width: grid.widths.reduce(0, +), height: grid.cells.count * 44))
    needsDisplay = true
  }
  override func mouseDown(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    var x = 0
    for c in grid.widths.indices {
      x += grid.widths[c]
      if p.x < CGFloat(x) {
        if grid.cells.indices.contains(Int(p.y / 44)) { select?(Int(p.y / 44), c) }
        return
      }
    }
  }
  override func draw(_ dirty: NSRect) {
    for r in grid.cells.indices {
      for c in grid.widths.indices {
        let s = grid.span(r, c)
        guard s.row == r, s.col == c else { continue }
        let rect = NSRect(
          x: grid.widths.prefix(c).reduce(0, +), y: r * 44,
          width: grid.widths[c..<(c + s.across)].reduce(0, +), height: s.down * 44)
        guard rect.intersects(dirty) else { continue }
        let header = grid.header && r == 0
        if header {
          NSColor.quaternaryLabelColor.setFill()
          rect.fill()
        }
        (s == selected ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        let path = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
        path.lineWidth = selected == s ? 2 : 1
        path.stroke()
        (grid.cells[r][c] as NSString).draw(
          in: rect.insetBy(dx: 6, dy: 5),
          withAttributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: header ? .bold : .regular),
            .foregroundColor: NSColor.labelColor,
          ])
      }
    }
  }
}
