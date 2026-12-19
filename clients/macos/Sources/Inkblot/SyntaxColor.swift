import SwiftUI

// Only transient layout attributes are painted. Offscreen content remains plain text.
enum SyntaxColor {
  enum Kind: Int { case comment = 1, string, number, keyword, identifier }
  struct Token: Equatable {
    let range: NSRange
    let kind: Kind
  }
  static let languages: [String: String] = [
    "swift":
      "actor async await associatedtype case catch class defer enum extension fileprivate func guard import in init internal let mutating nil override private protocol public repeat self some static struct throw throws try var weak where",
    "python":
      "and as assert async await class def del elif except finally from global import in is lambda nonlocal not or pass raise try with yield None True False",
    "javascript":
      "async await catch class const delete export extends finally from function import in instanceof let new of this throw try typeof undefined var",
    "typescript":
      "async await catch class const declare enum export extends from function import in interface keyof let new number of private public readonly string this throw try type typeof undefined var",
    "java":
      "abstract boolean byte catch char class double extends final float implements import instanceof int interface long new package private protected public static super this throws throw try void",
    "kotlin":
      "as class data fun import in interface is object package private public return suspend val var when",
    "go":
      "chan const defer fallthrough func go import interface map nil package range select struct type var",
    "rust":
      "as async await crate enum fn impl in let match mod move mut pub ref self struct trait type unsafe use where",
    "c":
      "auto char const double enum extern float int long short signed sizeof static struct typedef union unsigned void volatile",
    "cpp":
      "auto bool char class const constexpr double enum float int long namespace new private public sizeof static struct template typename using void virtual",
    "csharp":
      "async await bool class double enum float foreach in int interface namespace new private public static string using var void",
    "ruby":
      "begin class def do elsif end ensure false in module nil rescue self then true unless until yield",
    "php": "class echo extends foreach function include namespace new private public static use",
    "sql":
      "select from where and or group by having order asc desc inner outer left right join on null as create table update insert into values delete drop distinct limit union alter set primary key",
    "bash": "do done elif esac export fi function in local then until echo",
    "json": "true false null", "yaml": "true false yes no on off null",
    "html":
      "html head body main article section div span a script style title img button input p class href src id",
    "css":
      "display color background margin padding width height border position flex grid font size auto solid none",
    "markdown": "",
  ]
  static let words = languages.mapValues { Set($0.split(separator: " ").map(String.init)) }
  static let common = Set(
    "if else for while break continue return switch case default true false null".components(
      separatedBy: " "))
  static func makePatterns(lexicalOnly: Bool) -> [String: NSRegularExpression] {
    var result = [String: NSRegularExpression]()
    for lang in languages.keys {
      var comments = #"//[^\n]*|/\*[\s\S]*?(?:\*/|\z)"#
      if ["bash", "python", "ruby", "yaml"].contains(lang) { comments = #"#[^\n]*"# }
      if lang == "sql" { comments = #"--[^\n]*|/\*[\s\S]*?(?:\*/|\z)"# }
      if lang == "html" || lang == "markdown" { comments = #"<!--[\s\S]*?(?:-->|\z)"# }
      if lang == "css" { comments = #"/\*[\s\S]*?(?:\*/|\z)"# }
      if lang == "json" { comments = #"(?!)"# }
      if lang == "markdown" { comments += #"|^#{1,6} [^\n]*"# }
      var strings = #""(?:\\.|[^"\\\n])*(?:"|$)|'(?:\\.|[^'\\\n])*(?:'|$)|`[^`\n]*`"#
      if ["swift", "python", "java", "kotlin"].contains(lang) {
        strings = #""""[\s\S]*?(?:"""|\z)|"# + strings
      }
      if lang == "python" { strings = #"'{3}[\s\S]*?(?:'{3}|\z)|"# + strings }
      if ["javascript", "typescript", "go"].contains(lang) {
        strings = #"`(?:\\.|[^`\\])*(?:`|\z)|"# + strings
      }
      var expression = "(" + comments + ")|(" + strings + ")"
      if !lexicalOnly {
        expression += #"|(\b(?:0[xX][0-9A-Fa-f]+|\d+(?:\.\d+)?)\b)|([A-Za-z_$][A-Za-z_0-9$]*)"#
      }
      result[lang] = try! NSRegularExpression(pattern: expression, options: .anchorsMatchLines)
    }
    return result
  }
  static let patterns = makePatterns(lexicalOnly: false)
  static let contexts = makePatterns(lexicalOnly: true)
  static func tokens(_ source: String, language: String, range: NSRange? = nil) -> [Token] {
    guard let pattern = patterns[language], let keys = words[language] else { return [] }
    let raw = source as NSString
    let target = range ?? NSRange(location: 0, length: raw.length)
    guard target.length > 0 else { return [] }
    var bounds = target
    // Begin at a line boundary, carrying a literal/comment across the viewport
    // even when its opening delimiter is thousands of lines above it.
    if target.location > 0 {
      let line = raw.lineRange(for: NSRange(location: target.location, length: 0))
      var start = line.location
      if start > 0, let context = contexts[language] {
        context.enumerateMatches(
          in: source, range: NSRange(location: 0, length: NSMaxRange(target))
        ) {
          match, _, stop in
          guard let match else { return }
          if match.range.location >= start {
            stop.pointee = true
          } else if NSMaxRange(match.range) > start {
            start = match.range.location
            stop.pointee = true
          }
        }
      }
      bounds = NSRange(location: start, length: NSMaxRange(target) - start)
    }
    var out = [Token]()
    pattern.enumerateMatches(in: source, range: bounds) { m, _, _ in
      guard let m else { return }
      let clipped = NSIntersectionRange(m.range, target)
      guard clipped.length > 0 else { return }
      if m.range(at: 4).location != NSNotFound {
        let word = raw.substring(with: m.range)
        if keys.contains(language == "sql" ? word.lowercased() : word)
          || (language != "json" && common.contains(word))
        {
          out.append(Token(range: clipped, kind: .keyword))
        } else if NSMaxRange(m.range) < raw.length && raw.character(at: NSMaxRange(m.range)) == 40 {
          out.append(Token(range: clipped, kind: .identifier))
        }
      } else {
        let kind: Kind =
          m.range(at: 1).location != NSNotFound
          ? .comment : (m.range(at: 2).location != NSNotFound ? .string : .number)
        out.append(Token(range: clipped, kind: kind))
      }
    }
    return out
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
      let color: NSColor
      switch token.kind {
      case .keyword: color = .systemPurple
      case .identifier: color = .systemBlue
      case .comment: color = .secondaryLabelColor
      case .string: color = .systemRed
      case .number: color = .systemIndigo
      }
      manager.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: token.range)
    }
    return runs.count
  }
}
