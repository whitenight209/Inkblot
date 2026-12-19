import SwiftUI
import UniformTypeIdentifiers

extension InsertKind {
  var extra: Bool { ![.video, .grid, .link, .youtube].contains(self) }
  var aliases: String {
    switch self {
    case .grid: "complex table 병합"
    case .youtube: "유튜브"
    case .video: "비디오 영상"
    case .image: "사진 그림 photo"
    case .callout: "안내 경고 콜아웃"
    case .toggle: "펼치기 토글"
    case .diagram: "순서도 흐름도 flow"
    case .page: "문서 내부 메모"
    case .math: "공식 equation"
    case .decision: "의사결정 결론"
    case .file: "첨부 attachment"
    case .divider: "가로선 분리선"
    default: ""
    }
  }
}
struct OutlineEntry: Identifiable, Equatable {
  let id: Int
  let level: Int
  let title: String
  static func entries(_ source: String) -> [Self] {
    entries(Block.parse(source))
  }
  static func entries(_ blocks: [Block]) -> [Self] {
    blocks.compactMap { block in
      guard block.kind == .text, let level = Heading.level(block.source) else { return nil }
      return Self(id: block.id, level: level, title: RichRow(block.source).content.string)
    }
  }
  static func live(_ doc: RichDocument) -> [Self] {
    doc.rows.compactMap { row in
      guard let level = Heading.level(row.prefix) else { return nil }
      return Self(id: row.start, level: level, title: row.content.string)
    }
  }
}

private struct ExtraRecord: Codable {
  let kind: InsertKind
  let title: String
  let detail: String
  let option: String
  let address: String
}
extension Embed {
  static let extraPrefix = ":::inkblot-block "
  static let languages = [
    "text", "swift", "javascript", "typescript", "python", "java", "kotlin", "go", "rust", "c",
    "cpp", "csharp", "ruby", "php", "sql", "html", "css", "bash", "json", "yaml", "markdown",
  ]
  static let stages = ["예정", "진행 중", "검토 중", "완료", "보류"]
  static let tones = ["정보", "팁", "주의", "경고"]
  static func starter(_ kind: InsertKind) -> Self {
    var v = Self(kind: kind, title: kind.rawValue)
    switch kind {
    case .code: v.option = "swift"
    case .status:
      v.option = stages[1]
      v.title = ""
    case .decision: v.option = "제안"
    case .callout: v.option = tones[0]
    case .date: v.option = Self.dateString(.now)
    case .image, .file, .page: v.title = ""
    case .diagram: v.detail = "제안 -> 검토\n검토 -> 승인\n검토 -> 수정"
    case .math: v.detail = "E = mc^2"
    default: break
    }
    return v
  }
  var validExtra: Bool {
    switch kind {
    case .image, .file, .page: return UUID(uuidString: address) != nil
    case .code: return Self.languages.contains(option)
    case .diagram: return FlowEdge.parse(detail) != nil
    case .date: return Self.calendarDate(option) != nil
    case .math: return !detail.isEmpty
    default: return kind.extra
    }
  }
  static func dateString(_ date: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: date)
  }
  static func calendarDate(_ s: String) -> Date? {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    guard let d = f.date(from: s), f.string(from: d) == s else { return nil }
    return d
  }
  var extraSource: String {
    if kind == .divider { return "---" }
    if kind == .code {
      let longest =
        detail.components(separatedBy: "\n").map {
          $0.drop(while: { $0 == " " }).prefix(while: { $0 == "`" }).count
        }.max() ?? 0
      let fence = String(repeating: "`", count: max(3, longest + 1))
      return fence + option + " inkblot\n" + detail + "\n" + fence
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    guard
      let data = try? encoder.encode(
        ExtraRecord(kind: kind, title: title, detail: detail, option: option, address: address))
    else { return "" }
    return Self.extraPrefix + String(decoding: data, as: UTF8.self)
  }
  static func parseCode(_ s: String) -> Self? {
    let lines = s.components(separatedBy: "\n")
    guard lines.count >= 3, let first = lines.first, let last = lines.last, last.count >= 3,
      last.allSatisfy({ $0 == "`" }), first.hasPrefix(last), first.hasSuffix(" inkblot")
    else { return nil }
    var item = starter(.code)
    item.option = String(first.dropFirst(last.count).dropLast(" inkblot".count))
    item.detail = lines.dropFirst().dropLast().joined(separator: "\n")
    return item.validExtra && item.extraSource.utf8.elementsEqual(s.utf8) ? item : nil
  }
  static func parseExtra(_ s: String) -> Self? {
    if s == "---" { return starter(.divider) }
    if s.hasPrefix("```") { return parseCode(s) }
    guard s.hasPrefix(extraPrefix),
      let r = try? JSONDecoder().decode(
        ExtraRecord.self, from: Data(s.dropFirst(extraPrefix.count).utf8)), r.kind.extra,
      r.kind != .code, r.kind != .divider
    else { return nil }
    let item = Self(
      kind: r.kind, title: r.title, address: r.address, detail: r.detail, option: r.option)
    return item.validExtra ? item : nil
  }
}

enum AssetLibrary {
  static var folder: URL { ClipStore.folder.deletingLastPathComponent().appending(path: "Assets") }
  static func add(_ input: URL, image: Bool, in dir: URL = folder) throws -> String {
    guard input.isFileURL,
      try input.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
      !image || NSImage(contentsOf: input)?.isValid == true
    else { throw CocoaError(.fileReadCorruptFile) }
    let id = UUID().uuidString
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try FileManager.default.copyItem(
      at: input.resolvingSymlinksInPath(), to: dir.appending(path: id))
    return id
  }
  static func resolve(_ id: String, in dir: URL = folder) -> URL? {
    guard UUID(uuidString: id) != nil else { return nil }
    let url = dir.appending(path: id)
    guard
      url.resolvingSymlinksInPath().deletingLastPathComponent().path
        == dir.resolvingSymlinksInPath().path,
      (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    else { return nil }
    return url
  }
}
struct FlowEdge: Equatable {
  let from: String
  let to: String
  var label = ""
  static func parse(_ source: String) -> [Self]? {
    var lines = source.split(whereSeparator: \.isNewline).map {
      $0.trimmingCharacters(in: .whitespaces)
    }.filter { !$0.isEmpty }
    let labelled = lines.first == "flowchart LR"
    if labelled { lines.removeFirst() }
    var edges = [Self]()
    for line in lines {
      let delimiter = labelled ? "-->" : (line.contains("->") ? "->" : "→")
      let parts = line.components(separatedBy: delimiter).map {
        $0.trimmingCharacters(in: .whitespaces)
      }
      guard parts.count > 1, !parts[0].isEmpty else { return nil }
      var from = parts[0]
      for var to in parts.dropFirst() {
        var label = ""
        if labelled {
          if to.first == "|" {
            guard let end = to.dropFirst().firstIndex(of: "|") else { return nil }
            label = String(to[to.index(after: to.startIndex)..<end])
            to = String(to[to.index(after: end)...]).trimmingCharacters(in: .whitespaces)
            guard !label.isEmpty else { return nil }
          }
          guard !from.contains(where: { "[](){}|;".contains($0) }),
            !to.contains(where: { "[](){}|;".contains($0) })
          else { return nil }
        }
        guard !to.isEmpty else { return nil }
        edges.append(Self(from: from, to: to, label: label))
        from = to
      }
    }
    return edges.isEmpty ? nil : edges
  }
}
