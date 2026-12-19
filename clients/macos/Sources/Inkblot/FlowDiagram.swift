import SwiftUI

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

  func arrow(_ edge: FlowEdge) -> Path {
    guard let a = frames[edge.from], let b = frames[edge.to] else { return Path() }
    var path = Path()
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
      path.addLines([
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

struct FlowDiagram: View {
  let graph: FlowLayout
  var body: some View {
    ZStack(alignment: .topLeading) {
      Canvas { ctx, _ in
        for edge in graph.links {
          ctx.stroke(
            graph.arrow(edge), with: .color(.primary.opacity(0.65)),
            style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
      }
      ForEach(graph.links.indices, id: \.self) { i in
        let link = graph.links[i]
        if !link.label.isEmpty, let a = graph.frames[link.from], let b = graph.frames[link.to] {
          let adjacent = graph.levels[link.to] == (graph.levels[link.from] ?? 0) + 1
          Text(verbatim: link.label).font(.caption).lineLimit(1).frame(maxWidth: 76)
            .background(.background, in: Capsule()).help(link.label)
            .position(
              x: (a.maxX + b.minX) / 2,
              y: adjacent ? (a.midY + b.midY) / 2 : (a.maxX > b.minX ? 6 : 18))
        }
      }
      ForEach(graph.names, id: \.self) { name in
        if let box = graph.frames[name] {
          Text(verbatim: name).font(.system(size: 13, weight: .medium)).lineLimit(1).padding(
            .horizontal, 6
          )
          .frame(width: box.width, height: box.height)
          .background(.background, in: RoundedRectangle(cornerRadius: 7))
          .overlay(RoundedRectangle(cornerRadius: 7).stroke(.secondary.opacity(0.5)))
          .help(name)
          #if DEBUG
            .background(CardProbe(label: "node-" + name))
          #endif
          .position(x: box.midX, y: box.midY)
        }
      }
    }.frame(width: graph.size.width, height: graph.size.height)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(graph.links.map { "\($0.from) → \($0.to)" }.joined(separator: ", "))
  }
}
