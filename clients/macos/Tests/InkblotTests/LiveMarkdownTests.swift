import SwiftUI
import Testing

@testable import Inkblot

@MainActor struct LiveMarkdownTests {
  func editor(_ text: String = "") -> RichView {
    _ = NSApplication.shared
    let v = RichView(frame: NSRect(x: 0, y: 0, width: 560, height: 400))
    v.configure()
    v.load(text, size: 15)
    return v
  }
  func type(_ text: String, in v: RichView) {
    for ch in text { v.insertText(String(ch), replacementRange: v.selectedRange()) }
  }
  @Test func headingTest() {
    let v = editor()
    type("## ", in: v)
    #expect(v.string.isEmpty)
    #expect(v.document.source == "## ")
    type("Heading test", in: v)
    v.insertNewline(nil)
    #expect(v.string == "Heading test\n")
    #expect(v.document.source == "## Heading test\n")
  }
}

extension LiveMarkdownTests {
  @Test func levelsAndUndo() throws {
    for level in 1...6 {
      let v = editor()
      let hashes = String(repeating: "#", count: level)
      type(hashes, in: v)
      #expect(v.string == hashes)
      type(" ", in: v)
      #expect(v.selectedRange().location == 0)
      #expect(v.string.isEmpty && v.document.source == hashes + " ")
      #expect((v.typingAttributes[.font] as? NSFont)?.pointSize == 15 + Heading.sizes[level - 1])
      v.undo(nil)
      #expect(v.string == hashes && v.selectedRange().location == level)
      v.redo(nil)
      #expect(v.string == "" && v.selectedRange().location == 0)
      v.insertNewline(nil)
      #expect(v.string == "\n" && v.document.source == hashes + " \n")
      type("본문 👩🏽‍💻", in: v)
      #expect(v.document.source == hashes + " \n본문 👩🏽‍💻")
      let e = editor("앞줄\n기존 🌱\n끝")
      e.setSelectedRange(NSRange(location: 3, length: 0))
      type(hashes + " ", in: e)
      #expect(e.string == "앞줄\n기존 🌱\n끝" && e.selectedRange().location == 3)
      type("추가 ", in: e)
      #expect(e.document.source == "앞줄\n" + hashes + " 추가 기존 🌱\n끝")
      e.setSelectedRange((e.string as NSString).range(of: "기존"))
      type("변경", in: e)
      #expect(e.document.source == "앞줄\n" + hashes + " 추가 변경 🌱\n끝")
    }
  }
  @Test func literalAndFences() {
    for s in [
      "#", "#태그", "##tag", "####### not heading", "a # b", "\\# 제목", "    ## 들여쓰기", "`# 제목`",
    ] {
      let v = editor()
      type(s, in: v)
      #expect(v.document.source == (s == "a # b" ? "# " + s : s))
      #expect(v.string == (s.first == "`" ? "# 제목" : s))
    }
    for fence in ["```", "~~~", "````"] {
      let v = editor(fence + "swift\n\n" + fence)
      v.setSelectedRange(NSRange(location: fence.count + 6, length: 0))
      type("## 코드", in: v)
      #expect(v.string == fence + "swift\n## 코드\n" + fence)
      #expect(v.document.source == v.string)
    }
  }
  @Test func liveInlineAndPaste() {
    let v = editor("본문\n\n끝")
    v.setSelectedRange(NSRange(location: 3, length: 0))
    type("### **강조** 다음", in: v)
    #expect(v.string == "본문\n강조 다음\n끝")
    #expect(v.document.source == "본문\n### **강조** 다음\n끝")
    #expect(v.selectedRange().location == "본문\n강조 다음".utf16.count)
    let text = "## 하나\n#### 둘 🌷\n###### 셋"
    let e = editor("위\n대체\n아래")
    e.insertText(text, replacementRange: NSRange(location: 2, length: 2))
    #expect(e.string == "위\n하나\n둘 🌷\n셋\n아래")
    #expect(e.selectedRange().location == "위\n하나\n둘 🌷\n셋".utf16.count)
    #expect(e.document.source == "위\n" + text + "\n아래")
  }
  @Test func gridPersistence() throws {
    var grid = ComplexGrid()
    grid.cells[1][1] = "열 | 값 🌿\n다음"
    let merged = grid.merge(.init(row: 0, col: 0, down: 2, across: 2))
    #expect(merged && grid.valid)
    grid.add(row: true, at: 1)
    grid.add(row: false, at: 1)
    #expect(grid.span(2, 2).across == 3)
    grid.remove(row: false, at: 1)
    grid.remove(row: true, at: 1)
    let item = Embed(kind: .grid, title: "복합 표", grid: grid)
    #expect(Embed.parse(item.source) == item)
    let split = grid.merge(.init(row: 0, col: 0, down: 1, across: 1))
    #expect(split && grid.cells[1][1] == "열 | 값 🌿\n다음")
    #expect(Embed.parse(":::inkblot-grid {oops}") == nil)
  }
  @Test func mediaLinks() throws {
    let link = try #require(Embed.parse("[웹](https://example.com/path?q=abc)"))
    #expect(link.kind == .link && Embed.parse(link.source) == link)
    for url in [
      "https://youtu.be/abcdefghijk", "https://www.youtube.com/watch?v=abcdefghijk&t=5",
      "https://youtube.com/shorts/abcdefghijk",
    ] {
      let yt = try #require(Embed.parse("[영상](" + url + ")"))
      #expect(yt.kind == .youtube)
      #expect(yt.playerRequest?.url?.path == "/embed/abcdefghijk")
    }
    #expect(Embed.parse("[위험](javascript:alert(1))") == nil)
    #expect(Embed.parse("![파일](inkblot-video:../abc.mov)") == nil)
    #expect(Embed.parse("![원격](https://example.com/film.mp4)")?.kind == .video)
    #expect(Embed.parse("[주소](https://youtube.com.example.com/watch?v=abcdefghijk)")?.kind == .link)
    let fenced = "```\n" + link.source + "\n```"
    #expect(RichDocument(fenced).visible == fenced)
  }
}

extension LiveMarkdownTests {
  @Test func headingReplacementAndURLPaste() {
    let v = editor("# 이전 제목")
    v.setSelectedRange(NSRange(location: 0, length: 5))
    type("### 변경", in: v)
    #expect(v.document.source == "### 변경")
    #expect(v.string == "변경")
    v.insertNewline(nil)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.setString("https://youtu.be/abcdefghijk", forType: .string)
    #expect(v.pastePlain(board))
    #expect(v.document.rows[1].embed?.kind == .youtube)
    type("후속 입력", in: v)
    #expect(v.document.source.hasSuffix("\n후속 입력"))
    #expect(v.selectedRange().location == v.document.length)
  }
}

extension LiveMarkdownTests {
  @Test func incompleteRun() {
    let v = editor()
    type("**bold** and *ital", in: v)
    #expect(v.string == "bold and *ital")
    type("ic*.", in: v)
    #expect(v.string == "bold and italic.")
    #expect(v.document.source == "**bold** and *italic*.")
    v.setSelectedRange(NSRange(location: 0, length: 0))
    type("###### ", in: v)
    #expect(v.document.source == "###### **bold** and *italic*.")
    #expect(v.selectedRange().location == 0)
  }
}
