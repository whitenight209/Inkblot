import AppKit
import SwiftUI

enum Style: String, CaseIterable {
  case underline = "밑줄"
  case highlight = "강조"
  case dash = "대시 목록"
  case title = "제목"
  case heading = "머리말"
  case sub = "부머리말"
  case plain = "본문"
  case bold = "볼드체"
  case italic = "이탤릭체"
  case strike = "취소선"
  case code = "모노스타일"
  case bullet = "글머리 기호"
  case number = "번호 목록"
  case quote = "인용문"
  case task = "체크리스트"
  case table = "표"
  case link = "링크"
  var markers: (String, String) {
    switch self {
    case .underline: ("<u>", "</u>")
    case .highlight: ("==", "==")
    case .dash: ("- ", "")
    case .title: ("# ", "")
    case .heading: ("## ", "")
    case .sub: ("### ", "")
    case .plain: ("", "")
    case .bold: ("**", "**")
    case .italic: ("*", "*")
    case .strike: ("~~", "~~")
    case .code: ("`", "`")
    case .bullet: ("* ", "")
    case .number: ("1. ", "")
    case .quote: ("> ", "")
    case .task: ("- [ ] ", "")
    case .table: ("\n| 항목 | 내용 |\n| --- | --- |\n| A | B |\n", "")
    case .link: ("[", "](https://)")
    }
  }
}
enum Markdown {
  static func continuation(_ line: String) -> String? {
    guard let match = line.firstMatch(of: /^([ \t]*)([-*+] (?:\[[xX ]\] )?|[0-9]+\. |> )(.*)$/)
    else { return nil }
    if match.3.isEmpty { return "" }
    var marker = String(match.2).lowercased().replacingOccurrences(of: "[x]", with: "[ ]")
    if let n = Int(marker.dropLast(2)), n < Int.max { marker = "\(n+1). " }
    return String(match.1) + marker
  }
  static func toggled(_ text: String, index: Int) -> String {
    var lines = text.components(separatedBy: "\n")
    guard lines.indices.contains(index),
      let m = lines[index].firstMatch(of: /^\s*[-*+] \[([ xX])\]/)
    else { return text }
    lines[index].replaceSubrange(m.1.startIndex..<m.1.endIndex, with: m.1 == " " ? "x" : " ")
    return lines.joined(separator: "\n")
  }
}
@MainActor final class TextController: ObservableObject {
  let cache = BodyCache()
  weak var view: NSTextView?
  @Published var embedRequest: EmbedRequest?
  func focus() { if let view { view.window?.makeFirstResponder(view) } }
  func apply(_ style: Style) {
    guard let v = view, v.isEditable else { return }
    focus()
    if let rich = v as? RichView {
      rich.apply(style)
      return
    }
    let s = v.string as NSString
    var r = v.selectedRange()
    let (a, b) = style.markers
    if style == .table {
      v.insertText(a, replacementRange: r)
      return
    }
    if b.isEmpty {
      r = s.lineRange(for: r)
      let original = s.substring(with: r)
      var lines = original.components(separatedBy: "\n")
      let count = lines.count - (original.hasSuffix("\n") ? 1 : 0)
      for i in 0..<count {
        let prefix = style == .number ? "\(i+1). " : a
        let clean = lines[i].replacingOccurrences(
          of: #"^(#{1,6} |[-*+] (\[[xX ]\] )?|\d+\. |> )"#, with: "", options: .regularExpression)
        lines[i] = lines[i].hasPrefix(prefix) && !prefix.isEmpty ? clean : prefix + clean
      }
      let result = lines.joined(separator: "\n")
      v.insertText(result, replacementRange: r)
      v.setSelectedRange(
        NSRange(
          location: r.location + result.utf16.count - (original.hasSuffix("\n") ? 1 : 0), length: 0)
      )
    } else {
      let value = s.substring(with: r)
      let start = r.location - a.utf16.count
      let full = a + value + b
      if start >= 0, start + full.utf16.count <= s.length,
        s.substring(with: NSRange(location: start, length: full.utf16.count)) == full
      {
        v.insertText(value, replacementRange: NSRange(location: start, length: full.utf16.count))
        r.location = start
      } else {
        v.insertText(full, replacementRange: r)
        r.location += a.utf16.count
      }
      v.setSelectedRange(r)
    }
  }
}
class SourceTextView: NSTextView {
  override func unmarkText() {
    let wasMarked = hasMarkedText()
    super.unmarkText()
    if wasMarked { didChangeText() }
  }
}
struct Editor: NSViewRepresentable {
  @Binding var text: String
  let controller: TextController
  let size: CGFloat
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = BlockTextView.scrollableTextView()
    let v = scroll.documentView as! NSTextView
    v.isRichText = false
    v.allowsUndo = false
    v.usesFindBar = true
    v.isAutomaticQuoteSubstitutionEnabled = false
    v.isAutomaticDashSubstitutionEnabled = false
    v.isAutomaticTextReplacementEnabled = false
    v.isAutomaticSpellingCorrectionEnabled = false
    v.textContainerInset = NSSize(width: 21, height: 10)
    v.delegate = context.coordinator
    v.string = text
    context.coordinator.paint(v)
    controller.view = v
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {
    let v = scroll.documentView as! NSTextView
    let changed = context.coordinator.parent.size != size
    context.coordinator.parent = self
    guard !v.hasMarkedText() else { return }
    if !v.string.utf8.elementsEqual(text.utf8) {
      (v as? BlockTextView)?.resetHistory()
      let r = v.selectedRange()
      v.string = text
      v.setSelectedRange(NSRange(location: min(r.location, text.utf16.count), length: 0))
      context.coordinator.paint(v)
    } else if changed {
      context.coordinator.paint(v)
    }
  }
  @MainActor class Coordinator: NSObject, NSTextViewDelegate {
    var parent: Editor
    init(_ parent: Editor) { self.parent = parent }
    private var edit: (start: Int, length: Int)?
    func textView(
      _ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString value: String?
    ) -> Bool {
      edit = nil
      let raw = view.string as NSString
      if let value, !view.hasMarkedText(), !value.contains(where: { $0.isNewline }),
        NSMaxRange(range) <= raw.length,
        !raw.substring(with: range).contains(where: { $0.isNewline }),
        raw.range(of: "```").location == NSNotFound
      {
        edit = (range.location, raw.length - range.length + value.utf16.count)
      }
      return true
    }
    func textViewDidChangeSelection(_ note: Notification) {
      (note.object as? BlockTextView)?.selectionChanged()
    }
    func textDidChange(_ notification: Notification) {
      guard let v = notification.object as? NSTextView else { return }
      defer { edit = nil }
      guard !v.hasMarkedText() else { return }
      (v as? BlockTextView)?.remember(parent.text)
      parent.text = v.string
      if let edit, edit.length == v.textStorage?.length, edit.start <= edit.length,
        (v.string as NSString).range(of: "```").location == NSNotFound
      {
        paint(v, lineAt: edit.start)
      } else {
        paint(v)
      }
    }
    func textView(_ v: NSTextView, doCommandBy selector: Selector) -> Bool {
      guard selector == #selector(NSResponder.insertNewline(_:)), !v.hasMarkedText(),
        v.selectedRange().length == 0
      else { return false }
      let s = v.string as NSString
      let r = v.selectedRange()
      let start = s.lineRange(for: r).location
      let before = NSRange(location: start, length: r.location - start)
      guard let next = Markdown.continuation(s.substring(with: before)) else { return false }
      v.insertText(next.isEmpty ? "" : "\n" + next, replacementRange: next.isEmpty ? before : r)
      return true
    }
    func paint(_ v: NSTextView, lineAt: Int? = nil) {
      guard let storage = v.textStorage else { return }
      let size = parent.size
      let para = NSMutableParagraphStyle()
      para.lineSpacing = 4
      let base: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.labelColor,
        .paragraphStyle: para,
      ]
      let s = v.string as NSString
      storage.beginEditing()
      let target =
        lineAt.map { s.lineRange(for: NSRange(location: $0, length: 0)) }
        ?? NSRange(location: 0, length: s.length)
      storage.setAttributes(base, range: target)
      var pos = target.location
      var code = false
      while pos < NSMaxRange(target) {
        let range = s.lineRange(for: NSRange(location: pos, length: 0))
        let line = s.substring(with: range)
        if code || line.hasPrefix("```") {
          storage.addAttribute(
            .font, value: NSFont.monospacedSystemFont(ofSize: size - 1, weight: .regular),
            range: range)
          if line.hasPrefix("```") { code.toggle() }
        } else if Heading.level(line) != nil
          || (pos == 0 && line.first?.isLetter == true)
        {
          let delta: CGFloat = Heading.offset(line) ?? 10
          storage.addAttribute(
            .font, value: NSFont.boldSystemFont(ofSize: size + delta), range: range)
        } else if line.hasPrefix("- [x] ") {
          storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: range)
          storage.addAttribute(.strikethroughStyle, value: 1, range: range)
        }
        pos = NSMaxRange(range)
      }
      storage.endEditing()
      v.typingAttributes = base
    }
  }
}
