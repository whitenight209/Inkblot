import AppKit

// Only transient layout attributes are painted. Offscreen content remains plain text.
enum SyntaxColor {
  enum Kind: String { case comment, string, number, keyword, identifier }
  struct Token: Equatable {
    let range: NSRange
    let kind: Kind
  }
  static func tokens(_ source: String, language: String, range: NSRange? = nil) -> [Token] {
    let name = canonical(language)
    guard !name.isEmpty, !source.isEmpty else { return [] }
    let target = range ?? NSRange(location: 0, length: source.utf16.count)
    guard target.length > 0, target.location != NSNotFound else { return [] }
    return highlightCode(
      source: source, language: name, start: UInt32(clamping: target.location),
      end: UInt32(clamping: NSMaxRange(target))
    ).compactMap { run in
      guard let kind = Kind(rawValue: run.style) else { return nil }
      return Token(
        range: NSRange(location: Int(run.start), length: Int(run.end - run.start)), kind: kind)
    }
  }
  @MainActor static func viewport(_ v: NSTextView, length: Int) -> (
    visible: NSRange, paint: NSRange
  )? {
    guard length > 0, let manager = v.layoutManager, let container = v.textContainer else {
      return nil
    }
    let all = NSRange(location: 0, length: length)
    if length <= 24000 { return (all, all) }
    let origin = v.textContainerOrigin
    let glyphs = manager.glyphRange(
      forBoundingRect: v.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
    let visible = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    let start = max(0, min(length, visible.location) - 768)
    let end = min(length, start + 24000, max(start + 2048, NSMaxRange(visible) + 768))
    let area = (v.string as NSString).rangeOfComposedCharacterSequences(
      for: NSRange(location: start, length: end - start))
    return (visible, area)
  }
  @MainActor static func paint(_ v: NSTextView, language: String, window: NSRange? = nil) -> Int {
    guard !v.hasMarkedText(), let manager = v.layoutManager,
      let range = window ?? viewport(v, length: v.textStorage?.length ?? 0)?.paint
    else { return 0 }
    let text = v.string
    manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
    let runs = tokens(text, language: language, range: range)
    for token in runs {
      let color = token.kind.color
      manager.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: token.range)
    }
    return runs.count
  }
}

extension SyntaxColor.Kind {
  var color: NSColor {
    switch self {
    case .keyword: .systemPurple
    case .identifier: .systemBlue
    case .comment: .secondaryLabelColor
    case .string: .systemRed
    case .number: .systemIndigo
    }
  }
}
