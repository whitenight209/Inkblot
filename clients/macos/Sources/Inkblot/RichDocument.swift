import AppKit

// Offset arithmetic is in NSString units, the same units as NSTextInputClient.
struct Inline {
  static let key = NSAttributedString.Key("Inkblot.inline")
  static let styles: [Style] = [.bold, .italic, .underline, .strike, .highlight, .code]
  static func bit(_ style: Style) -> Int { styles.firstIndex(of: style).map { 1 << $0 } ?? 0 }
  static func flags(_ text: NSAttributedString, _ index: Int) -> Int {
    guard text.length > 0 else { return 0 }
    return text.attribute(key, at: min(max(0, index), text.length - 1), effectiveRange: nil) as? Int
      ?? 0
  }
  static func span(_ text: String, _ bits: Int = 0) -> NSAttributedString {
    NSAttributedString(string: text, attributes: [key: bits])
  }
  // A stack lets bold and italic share delimiters (***both***).
  static func hasMarkers(_ s: String) -> Bool {
    s.utf8.contains { $0 == 42 || $0 == 60 || $0 == 126 || $0 == 61 || $0 == 96 }
  }
  static func decode(_ s: String) -> NSAttributedString? {
    if !hasMarkers(s) {
      return span(s)
    }
    let out = NSMutableAttributedString(string: "")
    var rest = s[...]
    var bits = 0
    var stack = [Style]()
    var unfinished: Substring?
    var stableLength = 0
    var plain = ""
    func flush() {
      if !plain.isEmpty {
        out.append(span(plain, bits))
        plain = ""
      }
    }
    while !rest.isEmpty {
      if let last = stack.last, rest.hasPrefix(last.markers.1) {
        flush()
        rest = rest.dropFirst(last.markers.1.count)
        bits &= ~bit(last)
        stack.removeLast()
      } else if stack.last != .code,
        let style = styles.first(where: { rest.hasPrefix($0.markers.0) && bits & bit($0) == 0 })
      {
        flush()
        if stack.isEmpty {
          unfinished = rest
          stableLength = out.length
        }
        rest = rest.dropFirst(style.markers.0.count)
        stack.append(style)
        bits |= bit(style)
      } else {
        plain.append(rest.removeFirst())
      }
    }
    flush()
    // Keep completed spans styled while the next delimiter is still being typed.
    if !stack.isEmpty, let unfinished {
      out.deleteCharacters(in: NSRange(location: stableLength, length: out.length - stableLength))
      out.append(span(String(unfinished)))
    }
    guard encode(out).utf8.elementsEqual(s.utf8) else { return nil }
    return out
  }
  static func encode(_ value: NSAttributedString) -> String {
    var result = ""
    var open = [Style]()
    value.enumerateAttribute(key, in: NSRange(location: 0, length: value.length)) {
      attribute, range, _ in
      let bits = attribute as? Int ?? 0
      let next = styles.filter { bits & bit($0) != 0 }
      let shared = zip(open, next).prefix(while: { $0 == $1 }).count
      for style in open.dropFirst(shared).reversed() { result += style.markers.1 }
      for style in next.dropFirst(shared) { result += style.markers.0 }
      result += (value.string as NSString).substring(with: range)
      open = next
    }
    for style in open.reversed() { result += style.markers.1 }
    return result
  }
}

enum Heading {
  static let sizes: [CGFloat] = [10, 7, 5, 3, 1, 0]
  static func level(_ raw: String) -> Int? {
    guard raw.first == "#", let m = raw.firstMatch(of: /^(#{1,6})[ \t]/) else { return nil }
    return m.1.count
  }
  static func offset(_ prefix: String) -> CGFloat? { level(prefix).map { sizes[$0 - 1] } }
}
struct RichRow {
  var source: String
  var prefix = ""
  var label = ""
  var content: NSAttributedString
  private(set) var plain = false
  var literal = false
  var table: Block?
  var embed: Embed?
  var start = 0
  var bodyStart: Int { start + label.utf16.count }
  var end: Int { bodyStart + content.length }
  var task: Bool { prefix.lowercased().contains("[x]") || prefix.contains("[ ]") }
  var checked: Bool { prefix.lowercased().contains("[x]") }
  init(_ raw: String, literal: Bool = false, table: Block? = nil) {
    source = raw
    self.table = table
    content = Inline.span(raw)
    if table?.kind == .embed, let item = Embed.parse(raw) {
      embed = item
      self.literal = true
      content = Inline.span("\u{fffc}")
      return
    }
    if let table {
      let rows = MarkdownTable(table).cells
      content = Inline.span(
        rows.map { $0.map { $0.isEmpty ? "  " : $0 }.joined(separator: "\t") }.joined(
          separator: "\n"))
      return
    }
    // Hide only a recognized heading delimiter, even while its body is incomplete.
    if !literal, let level = Heading.level(raw) {
      prefix = String(raw.prefix(level + 1))
      let body = String(raw.dropFirst(level + 1))
      content = Inline.span(body)
      if !body.contains("\\"), !body.contains("]("), let decoded = Inline.decode(body) {
        content = decoded
      }
      return
    }
    // Unknown constructs remain literal, including escapes and raw HTML.
    if literal || raw.contains("\\") || raw.contains("](") || raw.contains("![")
      || raw.contains("<!--") || raw.hasPrefix("    ") || raw.hasPrefix("\t")
      || raw.hasPrefix("~~~") || raw == "---"
    {
      self.literal = true
      return
    }
    // Ordinary body lines already have a zero-style span. Only parse a list
    // prefix or inline styles when one of their opening bytes is present.
    let first = raw.utf8.first ?? 0
    let possibleList =
      first == 45 || first == 42 || first == 43 || first == 62
      || (48...57).contains(first)
    if !possibleList && !Inline.hasMarkers(raw) {
      plain = true
      return
    }
    if let m = raw.firstMatch(of: /^([-*+] (?:\[[xX ]\] )?|[0-9]+\. |> )/) {
      prefix = String(m.0)
    }
    let body = String(raw.dropFirst(prefix.count))
    guard let rich = Inline.decode(body) else {
      self.literal = true
      prefix = ""
      return
    }
    content = rich
    if task {
      label = checked ? "● " : "○ "
    } else if prefix == "* " || prefix == "+ " {
      label = "• "
    } else if prefix == "- " {
      label = "– "
    } else if prefix == "> " {
      label = "▎ "
    } else if prefix.hasSuffix(". ") {
      label = prefix
    }
  }
}

struct RichDocument {
  private(set) var source: String
  var rows: [RichRow] = []
  var length: Int { rows.last?.end ?? 0 }
  private(set) var visible = ""
  init(_ text: String, cancellable: Bool = false) {
    source = text
    let lines = text.components(separatedBy: "\n")
    var code: String?
    var index = 0
    let tables = Dictionary(
      uniqueKeysWithValues: Block.parseLines(lines, cancellable: cancellable).filter {
        $0.kind == .table || $0.kind == .embed
      }.map { ($0.id, $0) })
    while index < lines.count {
      if cancellable && Task.isCancelled {
        self = RichDocument("")
        return
      }
      var row: RichRow
      if let table = tables[index], code == nil {
        let stop =
          table.kind == .embed
          ? index + table.source.components(separatedBy: "\n").count
          : index + table.source.components(separatedBy: "\n").count + 1
        row = RichRow(lines[index..<stop].joined(separator: "\n"), table: table)
        index = stop
      } else {
        let line = lines[index]
        let trimmed = line.drop(while: { $0 == " " })
        let fence = String(
          trimmed.prefix(while: { $0 == trimmed.first && ($0 == "`" || $0 == "~") }))
        row = RichRow(line, literal: code != nil || fence.count >= 3)
        if fence.count >= 3 {
          if let start = code, fence.hasPrefix(start),
            trimmed.dropFirst(fence.count).allSatisfy({ $0.isWhitespace })
          {
            code = nil
          } else if code == nil {
            code = fence
          }
        }
        index += 1
      }
      row.start = rows.last.map { $0.end + 1 } ?? 0
      rows.append(row)
    }
    visible = rows.map { $0.label + $0.content.string }.joined(separator: "\n")
  }

  // Only reuse rows if editing cannot create or remove a structural boundary.
  // Fences, Markdown tables and embedded cards still go through the full parser.
  func updatingLine(_ i: Int, to line: String, source: String) -> RichDocument? {
    let old = rows[i]
    guard !old.literal, old.table == nil, !old.source.contains("|"), !line.contains("|"),
      !line.contains(where: { $0.isNewline }), !line.contains("```"), !line.contains("~~~"),
      Embed.parse(line) == nil
    else { return nil }
    var next = self
    var row = RichRow(line)
    row.start = old.start
    let delta = row.end - old.end
    next.rows[i] = row
    if delta != 0 {
      for j in (i + 1)..<rows.count { next.rows[j].start += delta }
    }
    next.source = source
    next.visible = (visible as NSString).replacingCharacters(
      in: NSRange(location: old.start, length: old.end - old.start),
      with: row.label + row.content.string)
    return next
  }
  func index(_ offset: Int) -> Int {
    var low = 0
    var high = rows.count
    while low < high {
      let mid = low + (high - low) / 2
      if rows[mid].start <= offset { low = mid + 1 } else { high = mid }
    }
    return max(0, low - 1)
  }
  func replacing(_ range: ClosedRange<Int>, with values: [String]) -> String {
    var raw = rows.map(\.source)
    raw.replaceSubrange(range, with: values)
    return raw.joined(separator: "\n")
  }
  // Never serialize unaffected rows. A table can only be changed through its sheet or source.
  func edit(_ range: NSRange, _ replacement: String, typing: Int? = nil) -> (String, Int, String?)?
  {
    guard NSMaxRange(range) <= length else { return nil }
    let a = index(range.location)
    let b = index(NSMaxRange(range))
    let first = rows[a]
    let last = rows[b]
    if a == b, first.table != nil, replacement == "\n", range.length == 0,
      range.location == first.end
    {
      return (replacing(a...b, with: [first.source, ""]), first.end + 1, nil)
    }
    guard !rows[a...b].contains(where: { $0.table != nil }) else { return nil }
    let start = max(0, range.location - first.bodyStart)
    let end = max(0, NSMaxRange(range) - last.bodyStart)
    let before = first.content.attributedSubstring(from: NSRange(location: 0, length: start))
    let after = last.content.attributedSubstring(
      from: NSRange(location: end, length: last.content.length - end))
    let prefix = (range.location < first.bodyStart && range.length > 0) ? "" : first.prefix
    let typingHeading = replacement.hasPrefix("#") && start == 0
    let bits =
      typingHeading
      ? 0 : typing ?? Inline.flags(first.content, range.length > 0 ? start : start - 1)
    let pieces = replacement.components(separatedBy: "\n")
    var lines = [String]()
    for (i, piece) in pieces.enumerated() {
      let body = NSMutableAttributedString(string: "")
      if i == 0 { body.append(before) }
      body.append(Inline.span(piece, first.literal ? 0 : bits))
      if i == pieces.count - 1 { body.append(after) }
      let encoded = Inline.encode(body)
      // Typing a fresh ATX prefix at the beginning of an existing heading changes
      // its level. Never rewrite a stored literal prefix just because it was loaded.
      let newHeading =
        i == 0 && Heading.level(prefix) != nil && Heading.level(encoded) != nil
        && (start == 0 || String(first.content.string.prefix(start)).allSatisfy { $0 == "#" })
        && piece.contains(where: { $0 == " " || $0 == "\t" })
      let line = (i == 0 && !newHeading ? prefix : "") + encoded
      lines.append(line)
    }
    let result = replacing(a...b, with: lines)
    let caret =
      first.start + (prefix.isEmpty ? 0 : first.label.utf16.count) + start + replacement.utf16.count
    return (result, caret, a == b && lines.count == 1 ? lines[0] : nil)
  }
  func inline(_ style: Style, range: NSRange) -> String? {
    let bit = Inline.bit(style)
    guard bit != 0, range.length > 0 else { return nil }
    let indices = index(range.location)...index(NSMaxRange(range) - 1)
    var raw = rows.map(\.source)
    var slices = [(Int, NSRange)]()
    var remove = true
    for i in indices {
      let row = rows[i]
      guard !row.literal, row.table == nil else { return nil }
      let lo = max(row.bodyStart, range.location)
      let hi = min(row.end, NSMaxRange(range))
      guard hi > lo else { continue }
      let slice = NSRange(location: lo - row.bodyStart, length: hi - lo)
      row.content.enumerateAttribute(Inline.key, in: slice) { v, _, _ in
        if (v as? Int ?? 0) & bit == 0 { remove = false }
      }
      slices.append((i, slice))
    }
    for (i, slice) in slices {
      let row = rows[i]
      let body = NSMutableAttributedString(attributedString: row.content)
      row.content.enumerateAttribute(Inline.key, in: slice) { v, r, _ in
        let old = v as? Int ?? 0
        body.addAttribute(Inline.key, value: remove ? old & ~bit : old | bit, range: r)
      }
      let encoded = Inline.encode(body)
      guard let decoded = Inline.decode(encoded), decoded.isEqual(to: body) else { return nil }
      raw[i] = row.prefix + encoded
    }
    return raw.joined(separator: "\n")
  }
  func block(_ style: Style, range: NSRange) -> (String, NSRange)? {
    let a = index(range.location)
    let b = index(max(range.location, NSMaxRange(range) - 1))
    var raw = rows.map(\.source)
    for i in a...b {
      let row = rows[i]
      guard row.table == nil, !row.literal else { return nil }
      let new = style == .number ? "\(i-a+1). " : style.markers.0
      let toggle =
        row.prefix == new || (style == .task && row.task)
        || (style == .number && row.prefix.hasSuffix(". "))
      raw[i] = (toggle ? "" : new) + String(row.source.dropFirst(row.prefix.count))
    }
    let next = RichDocument(raw.joined(separator: "\n"))
    guard next.rows.count == rows.count else { return nil }
    let start = next.rows[a].bodyStart + max(0, range.location - rows[a].bodyStart)
    let end = next.rows[b].bodyStart + max(0, NSMaxRange(range) - rows[b].bodyStart)
    return (next.source, NSRange(location: start, length: max(0, end - start)))
  }
}
