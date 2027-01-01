import AppKit

// A label denotes one vertex across all lines, including joins and cycles.
struct FlowLayout {
  let names: [String]
  let frames: [String: CGRect]
  let size: CGSize
  let links: [FlowEdge]
  let levels: [String: Int]

  init(_ edges: [FlowEdge]) {
    var ordered: [String] = []
    var seen = Set<String>()
    var degree: [String: Int] = [:]
    var outgoing: [String: [String]] = [:]
    for edge in edges {
      for label in [edge.from, edge.to] where seen.insert(label).inserted { ordered.append(label) }
      outgoing[edge.from, default: []].append(edge.to)
      degree[edge.to, default: 0] += 1
    }
    var queue = ordered.filter { degree[$0, default: 0] == 0 }
    var cursor = 0
    var seed = 0
    var visited = Set<String>()
    var rank = [String: Int]()
    while visited.count < ordered.count {
      // No source left: break a cycle for placement only, retaining every arrow.
      if cursor == queue.count {
        while visited.contains(ordered[seed]) { seed += 1 }
        queue.append(ordered[seed])
      }
      let name = queue[cursor]
      cursor += 1
      guard visited.insert(name).inserted else { continue }
      let column = rank[name] ?? 0
      rank[name] = column
      for target in outgoing[name] ?? [] where !visited.contains(target) {
        rank[target] = max(rank[target] ?? 0, column + 1)
        degree[target, default: 0] -= 1
        if degree[target] == 0 { queue.append(target) }
      }
    }
    let columns = Dictionary(grouping: ordered) { rank[$0] ?? 0 }
    let maxRows = columns.values.map(\.count).max() ?? 1
    let top: CGFloat = edges.contains { rank[$0.to] != (rank[$0.from] ?? 0) + 1 } ? 28 : 4
    let height = CGFloat(maxRows) * 48
    let gap: CGFloat = edges.contains { !$0.label.isEmpty } ? 112 : 46
    var left: CGFloat = 18
    var boxes = [String: CGRect]()
    for col in columns.keys.sorted() {
      let nodes = columns[col]!
      let width = nodes.reduce(CGFloat(68)) {
        max($0, min(320, CGFloat($1.prefix(21).count) * 15 + 24))
      }
      let start = top + (height - CGFloat(nodes.count) * 48) / 2
      for (row, name) in nodes.enumerated() {
        boxes[name] = CGRect(x: left, y: start + CGFloat(row) * 48 + 7, width: width, height: 34)
      }
      left += width + gap
    }
    frames = boxes
    names = ordered
    levels = rank
    links = edges
    size = CGSize(width: max(36, left - gap + 18), height: top + height + 4)
  }

  func arrow(_ edge: FlowEdge) -> CGMutablePath {
    guard let a = frames[edge.from], let b = frames[edge.to] else { return CGMutablePath() }
    let path = CGMutablePath()
    let start = CGPoint(x: a.maxX, y: a.midY)
    let end = CGPoint(x: b.minX, y: b.midY)
    path.move(to: start)
    if levels[edge.to] == (levels[edge.from] ?? 0) + 1 {
      path.addCurve(
        to: end, control1: CGPoint(x: start.x + 22, y: start.y),
        control2: CGPoint(x: end.x - 22, y: end.y))
    } else {
      // Route returns and long connections through the gaps outside the node boxes.
      let lane: CGFloat = start.x > end.x ? 6 : 18
      path.addLines(between: [
        CGPoint(x: start.x + 12, y: start.y), CGPoint(x: start.x + 12, y: lane),
        CGPoint(x: end.x - 12, y: lane), CGPoint(x: end.x - 12, y: end.y), end,
      ])
    }
    path.move(to: CGPoint(x: end.x - 7, y: end.y - 4))
    path.addLine(to: end)
    path.addLine(to: CGPoint(x: end.x - 7, y: end.y + 4))
    return path
  }
}

class FlippedView: NSView { override var isFlipped: Bool { true } }
extension NSView {
  #if DEBUG
    func mark(_ role: String) {
      let marker = CardProbe.Marker(frame: bounds)
      marker.role = role
      marker.autoresizingMask = [.width, .height]
      addSubview(marker)
    }
  #endif
  func scroller() -> NSScrollView {
    let scroll = NSScrollView()
    scroll.hasHorizontalScroller = true
    scroll.hasVerticalScroller = true
    scroll.useSmallScrollers()
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    scroll.documentView = self
    return scroll
  }
}
final class FlowDiagram: FlippedView {
  let graph: FlowLayout
  init(graph: FlowLayout) {
    self.graph = graph
    super.init(frame: CGRect(origin: .zero, size: graph.size))
    func label(_ title: String, _ rect: CGRect, _ node: Bool) {
      let field = NSTextField(labelWithString: title)
      field.toolTip = title
      field.font = .systemFont(ofSize: node ? 13 : 11, weight: .medium)
      field.lineBreakMode = .byTruncatingTail
      field.alignment = .center
      field.frame = rect.insetBy(dx: 4, dy: (rect.height - field.intrinsicContentSize.height) / 2)
      addSubview(field)
      #if DEBUG
        if node { field.mark("node-" + title) }
      #endif
    }
    for name in graph.names { if let rect = graph.frames[name] { label(name, rect, true) } }
    for e in graph.links where !e.label.isEmpty {
      guard let a = graph.frames[e.from], let b = graph.frames[e.to] else { continue }
      let next = graph.levels[e.to] == (graph.levels[e.from] ?? 0) + 1
      let y = next ? (a.midY + b.midY) / 2 : (a.maxX > b.minX ? 6.0 : 18.0)
      label(e.label, CGRect(x: (a.maxX + b.minX) / 2 - 38, y: y - 8, width: 76, height: 16), false)
      if let f = subviews.last as? NSTextField {
        f.drawsBackground = true
        f.backgroundColor = .textBackgroundColor
      }
    }
    setAccessibilityLabel(graph.links.map { $0.from + " → " + $0.to }.joined(separator: ", "))
  }
  required init?(coder: NSCoder) { nil }
  override func draw(_ rect: NSRect) {
    guard let c = NSGraphicsContext.current?.cgContext else { return }
    c.setStrokeColor(NSColor.secondaryLabelColor.cgColor)
    c.setLineWidth(1.6)
    for e in graph.links {
      c.addPath(graph.arrow(e))
      c.strokePath()
    }
    NSColor.textBackgroundColor.setFill()
    NSColor.separatorColor.setStroke()
    for box in graph.frames.values {
      let path = NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7)
      path.fill()
      path.stroke()
    }
  }
}
extension CGPath {
  var boundingRect: CGRect { boundingBoxOfPath }
}
