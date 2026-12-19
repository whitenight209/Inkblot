import SwiftUI
import Testing

@testable import Inkblot

struct RichTests {
  @Test func roundTrip() throws {
    let body =
      "# 제목\n## 머리말\n**굵게** *기울임* <u>밑줄</u> ~~취소~~\n- [x] 완료\n> 인용\n1. 숫자\n\n```swift\n**원본**\n```\n[링크](https://example.com)\n| A | B |\n| --- | --- |\n| C | D |\n"
    let d = RichDocument(body)
    #expect(d.rows.map(\.source).joined(separator: "\n") == body)
    #expect(d.visible.hasPrefix("제목\n머리말\n굵게 기울임 밑줄 취소\n● 완료"))
    let new = try #require(d.edit(NSRange(location: 0, length: 2), "변경"))
    #expect(new.0 == body.replacingOccurrences(of: "제목", with: "변경"))
    let table = try #require(d.rows.first { $0.table != nil })
    #expect(d.edit(NSRange(location: table.start, length: 1), "X") == nil)
    #expect(d.rows[8].literal)
    #expect(d.rows[10].literal)
  }
  @Test func unicode() throws {
    let s = "👩🏽‍💻 한글 👨‍👩‍👧‍👦"
    let r = (s as NSString).range(of: "한글")
    for style in [Style.bold, .italic, .underline, .strike, .highlight, .code] {
      let encoded = try #require(RichDocument(s).inline(style, range: r))
      let d = RichDocument(encoded)
      #expect(d.visible == s)
      #expect(d.inline(style, range: r) == s)
      #expect(d.edit(r, "한글 입력")?.0 == encoded.replacingOccurrences(of: "한글", with: "한글 입력"))
    }
    let multi = RichDocument("가\n나")
    #expect(multi.block(.number, range: NSRange(location: 0, length: 3))?.0 == "1. 가\n2. 나")
  }
  @Test @MainActor func richActions() throws {
    _ = NSApplication.shared
    let view = RichView(frame: NSRect(x: 0, y: 0, width: 500, height: 320))
    view.configure()
    view.load("하나 🌱", size: 15)
    view.setSelectedRange(NSRange(location: 0, length: 2))
    let manager = try #require(view.undoManager)
    manager.groupsByEvent = false
    manager.beginUndoGrouping()
    view.apply(.bold)
    manager.endUndoGrouping()
    #expect(view.document.source == "**하나** 🌱")
    #expect(view.string == "하나 🌱")
    manager.undo()
    #expect(view.document.source == "하나 🌱")
    manager.redo()
    #expect(view.document.source == "**하나** 🌱")
    manager.beginUndoGrouping()
    view.apply(.task)
    #expect(view.activate(0))
    #expect(view.document.source == "- [x] **하나** 🌱")
    manager.endUndoGrouping()
    manager.undo()
    #expect(view.document.source == "**하나** 🌱")
    manager.beginUndoGrouping()
    view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
    view.apply(.underline)
    view.insertText("한글", replacementRange: view.selectedRange())
    manager.endUndoGrouping()
    #expect(view.document.source == "**하나** 🌱<u>한글</u>")
    manager.undo()
    #expect(view.document.source == "**하나** 🌱")
  }
}

@Test @MainActor func richParagraphActions() throws {
  _ = NSApplication.shared
  let v = RichView(frame: NSRect(x: 0, y: 0, width: 420, height: 320))
  v.configure()
  v.load("", size: 15)
  v.insertText("새 메모", replacementRange: v.selectedRange())
  #expect(v.document.source == "# 새 메모")
  v.apply(.plain)
  #expect(v.document.source == "새 메모")
  v.apply(.heading)
  #expect(v.document.source == "## 새 메모")
  v.apply(.bullet)
  #expect(v.string == "• 새 메모")
  v.insertNewline(nil)
  #expect(v.document.source == "* 새 메모\n* ")
  v.insertNewline(nil)
  #expect(v.document.source == "* 새 메모\n")
  v.apply(.number)
  v.insertText("첫째", replacementRange: v.selectedRange())
  v.insertNewline(nil)
  #expect(v.document.source.hasSuffix("1. 첫째\n2. "))
  v.apply(.task)
  v.insertText("확인", replacementRange: v.selectedRange())
  #expect(v.document.source.hasSuffix("- [ ] 확인"))
  var clicked: Block?
  v.openTable = { clicked = $0 }
  v.apply(.table)
  let block = try #require(clicked)
  let original = v.document.source
  var table = MarkdownTable(block)
  table.cells[1][0] = "값 👋"
  let edited = try #require(table.replacing(block, in: original))
  v.commit(edited, v.selectedRange())
  #expect(v.string.contains("값 👋"))
  v.undoManager?.undo()
  #expect(v.document.source == original)
  v.undoManager?.redo()
  #expect(v.document.source == edited)
}

@Test @MainActor func combinedTraits() throws {
  let original = "테스트"
  let all = NSRange(location: 0, length: original.utf16.count)
  var d = RichDocument(original)
  for style in [Style.bold, .italic, .underline, .strike] {
    d = RichDocument(try #require(d.inline(style, range: all)))
    #expect(d.visible == original)
  }
  let display = d.display(15)
  let font = try #require(display.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
  #expect(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
  #expect(display.attribute(.obliqueness, at: 0, effectiveRange: nil) != nil)
  #expect(display.attribute(.underlineStyle, at: 0, effectiveRange: nil) != nil)
  #expect(display.attribute(.strikethroughStyle, at: 0, effectiveRange: nil) != nil)
  for style in [Style.strike, .bold, .italic, .underline] {
    d = RichDocument(try #require(d.inline(style, range: all)))
  }
  #expect(d.source == original)
}

@Test func untouchedTable() throws {
  let body = "본문\n첫 열 | 둘째 열\n:--- | ---:\n A | B   \n\n이후"
  let block = try #require(Block.parse(body).first { $0.kind == .table })
  let table = MarkdownTable(block, separator: ":--- | ---:")
  #expect(table.replacing(block, in: body)?.utf8.elementsEqual(body.utf8) == true)
}

@Test @MainActor func compositionCancelAndDelete() throws {
  _ = NSApplication.shared
  let view = RichView(frame: NSRect(x: 0, y: 0, width: 500, height: 320))
  view.configure()
  let original = "# 한글\n**🌱**"
  view.load(original, size: 15)
  view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
  view.deleteBackward(nil)
  #expect(view.document.source == "# 한글\n")
  view.undoManager?.undo()
  #expect(view.document.source == original)
  view.setSelectedRange(NSRange(location: 2, length: 0))
  let unset = NSRange(location: NSNotFound, length: 0)
  view.setMarkedText("ㄴ", selectedRange: NSRange(location: 1, length: 0), replacementRange: unset)
  view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: unset)
  view.unmarkText()
  #expect(view.document.source == original)
  #expect(!view.hasMarkedText())
}
