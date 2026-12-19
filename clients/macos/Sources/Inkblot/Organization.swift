import AppKit

enum Criterion: String, CaseIterable, Codable {
  case pinned = "고정됨"
  case attachment = "첨부 파일"
  case task = "미완료 항목"
  case done = "완료 항목"
  case table = "표"
  case tag = "태그"
  case sketch = "스케치"
  case today = "오늘 수정"
  case week = "지난 7일 수정"
  case month = "지난 30일 수정"
  func accepts(_ n: Note, now: Date) -> Bool {
    switch self {
    case .pinned: n.pinned
    case .attachment: !n.attachments.isEmpty
    case .sketch: n.attachments.contains { $0.strokes != nil }
    case .tag: !n.tags.isEmpty
    case .table:
      (n.body.contains("|") || n.body.contains(Embed.gridPrefix))
        && Block.parse(n.body).contains {
          $0.kind == .table || ($0.kind == .embed && Embed.parse($0.source)?.kind == .grid)
        }
    case .task, .done:
      Self.checklist(n.body, done: self == .done)
    case .today, .week, .month:
      (Calendar.current.dateComponents(
        [.day], from: Calendar.current.startOfDay(for: n.updated),
        to: Calendar.current.startOfDay(for: now)
      ).day ?? 100) < (self == .today ? 1 : self == .week ? 7 : 30)
    }
  }
  private static func checklist(_ text: String, done: Bool) -> Bool {
    guard text.utf8.contains(91) else { return false }
    func test(_ line: Substring) -> Bool {
      guard let match = line.firstMatch(of: /^\s*[-*+] \[([ xX])\]/) else { return false }
      return (match.1 != " ") == done
    }
    // Fenced code and tables can contain checkbox-looking text.
    if text.utf8.contains(13) || text.contains("|") || text.contains("```") || text.contains("~~~")
    {
      return Block.parse(text).contains { $0.kind == .text && test($0.source[...]) }
    }
    var rest = text[...]
    while let end = rest.firstIndex(of: "\n") {
      if test(rest[..<end]) { return true }
      rest = rest[rest.index(after: end)...]
    }
    return test(rest)
  }
}
extension Smart {
  func matches(_ n: Note, now: Date = Date()) -> Bool {
    var checks = query.split(whereSeparator: \.isWhitespace).map { term -> Bool in
      if term.hasPrefix("#"), term.count > 1 {
        return n.tags.contains {
          $0.localizedCaseInsensitiveCompare(String(term.dropFirst())) == .orderedSame
        }
      }
      return n.searchable.localizedStandardContains(String(term))
    }
    checks += (conditions ?? []).map { $0.accepts(n, now: now) }
    return any == true ? checks.contains(true) : checks.allSatisfy { $0 }
  }
}
extension Note {
  var searchable: String {
    if attachments.isEmpty { return body }
    return ([body] + attachments.flatMap { [$0.name, $0.recognized ?? ""] }).joined(separator: "\n")
  }
}
extension Library {
  func ancestors(_ id: UUID) -> [Folder] {
    var seen: Set<UUID> = [id]
    var result: [Folder] = []
    var cursor = folders.first { $0.id == id }?.parent
    while let key = cursor, seen.insert(key).inserted,
      let f = folders.first(where: { $0.id == key })
    {
      result.append(f)
      cursor = f.parent
    }
    return result.reversed()
  }
  var validTree: Bool {
    guard folders.first?.parent == nil else { return false }
    let keys = Set(folders.map(\.id))
    return folders.allSatisfy { f in
      guard let p = f.parent else { return true }
      return keys.contains(p) && p != f.id && !ancestors(p).contains { $0.id == f.id }
    }
  }
  func path(_ f: Folder) -> String { (ancestors(f.id) + [f]).map(\.name).joined(separator: " › ") }
  func descendantsList(_ parent: UUID? = nil, hidden: Set<UUID> = []) -> [Folder] {
    let children = Dictionary(grouping: folders, by: \.parent)
    var result = [Folder]()
    var pending = Array((children[parent] ?? []).reversed())
    while let folder = pending.popLast() {
      result.append(folder)
      if !hidden.contains(folder.id), let nested = children[folder.id] {
        pending.append(contentsOf: nested.reversed())
      }
    }
    return result
  }
  @discardableResult mutating func reparent(_ id: UUID, to parent: UUID?) -> Bool {
    guard let i = folders.firstIndex(where: { $0.id == id }), i != 0 else { return false }
    let old = folders[i].parent
    folders[i].parent = parent
    if !validTree {
      folders[i].parent = old
      return false
    }
    return true
  }
}
