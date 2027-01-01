import AppKit
import Testing
@testable import Inkblot

private struct BlockCase: Sendable, CustomStringConvertible {
  let action: String
  let query: String
  let type: String
  var description: String { action }
  init(_ a: String, _ q: String, _ t: String) { action = a; query = q; type = t }
}

private let blocks = [
  BlockCase("task", "todo", "taskList"), BlockCase("table", "table", "table"),
  BlockCase("codeBlock", "code", "codeBlock"), BlockCase("title", "h1", "heading"),
  BlockCase("heading", "h2", "heading"), BlockCase("sub", "h3", "heading"),
  BlockCase("bullet", "bullet", "bulletList"), BlockCase("number", "number", "orderedList"),
  BlockCase("quote", "quote", "blockquote")
]

private let samples = ["한글", "a", "🧑🏽‍💻", "🇰🇷", "e\u{301}", "테스트 123", "中文", "العربية", "1️⃣", "👨‍👩‍👧‍👦"]
private let occupied = ["본문 🌱", "# 제목", "## 머리말", "### 부제목", "- [ ] 할 일", "- [x] 완료",
  "1. 번호", "> 인용", "**진하게**", "앞 `code` 뒤", "```swift\nlet x = 1\n```",
  "| A | B |\n| --- | --- |\n| C | D |", "링크 [예시](https://example.org)", "한글 👨‍👩‍👧‍👦",
  "שָׁלוֹם", "日本語", "Café", "A\u{0301}B", "📌 첫 단어", "---"]

@Suite(.serialized)
@MainActor
private struct ComponentTests {
  func editor(_ body: String, width: CGFloat = 520) -> TreeTextView {
    _ = NSApplication.shared
    let v = TreeTextView(frame: NSRect(x: 0, y: 0, width: width, height: 440))
    v.delegate = v
    v.isRichText = false
    v.isAutomaticQuoteSubstitutionEnabled = false
    v.isAutomaticDashSubstitutionEnabled = false
    v.load(.importing(body), size: 15)
    return v
  }

  func type(_ text: String, _ view: TreeTextView) {
    for character in text { view.insertText(String(character), replacementRange: view.selectedRange()) }
  }

  func checkHistory(_ view: TreeTextView, before: DocumentNode) throws {
    let after = try #require(view.document)
    #expect(after != before)
    let reopened = editor("")
    reopened.load(try DocumentNode.decode(after.json), size: 15)
    #expect(reopened.string == view.string)
    #expect(reopened.document == after)
    view.run("undo")
    #expect(view.document == before)
    #expect(view.string == before.plain)
    view.run("redo")
    #expect(view.document == after)
    #expect(view.string == after.plain)
  }

  // Every combination exercises the AppKit action, document tree and undo history.
  @Test(arguments: blocks, occupied)
  func insertBelowExisting(_ component: BlockCase, _ source: String) throws {
    let v = editor("이전\n" + source + "\n다음")
    let before = try #require(v.document)
    let old = try #require(before.content)
    let last = (v.string as NSString).range(of: "\n다음").location
    v.setSelectedRange(NSRange(location: last, length: 0))
    v.run(component.action)
    let rows = try #require(v.document?.content)
    try #require(rows.count == old.count + 1)
    #expect(Array(rows.dropLast(2)) == Array(old.dropLast()))
    #expect(rows.last == old.last)
    #expect(rows[rows.count - 2].type == component.type)
    #expect(v.selectedRange() == NSRange(location: last + 1, length: 0))
    try checkHistory(v, before: before)
  }

  @Test(arguments: blocks, ["", " ", "   ", "\t", "　", "\u{00a0}"])
  func replaceOnlyBlankParagraph(_ component: BlockCase, _ blank: String) throws {
    let v = editor("앞\n" + blank + "\n뒤")
    let before = try #require(v.document)
    v.setSelectedRange(NSRange(location: 2, length: 0))
    v.run(component.action)
    let rows = try #require(v.document?.content)
    try #require(rows.count == 3)
    #expect(rows[1].type == component.type)
    #expect(rows.first == before.content?.first)
    #expect(rows.last == before.content?.last)
    #expect(v.selectedRange().location == 2)
    try checkHistory(v, before: before)
  }

  @Test(arguments: blocks, ["|", "첫 줄\n|", "처음\n|\n끝", "이전 |나머지", "🌱 |", "앞\n  |\n뒤"])
  func slashAtCaret(_ component: BlockCase, _ fixture: String) throws {
    let parts = fixture.components(separatedBy: "|")
    let v = editor(parts.joined())
    let old = try #require(v.document?.content)
    let pos = parts[0].utf16.count
    v.setSelectedRange(NSRange(location: pos, length: 0))
    type("/" + component.query, v)
    let menu = try #require(v.insertionMenu)
    let choice = try #require(menu.current)
    try #require(choice.action == component.action)
    let before = try #require(v.document)
    v.choose(choice)
    #expect(v.insertionMenu == nil)
    var rows = try #require(v.document?.content)
    let line = parts[0].components(separatedBy: "\n").count - 1
    let empty = parts.joined().components(separatedBy: "\n")[line].trimmingCharacters(in: .whitespaces).isEmpty
    let inserted = line + (empty ? 0 : 1)
    try #require(rows.indices.contains(inserted))
    let block = rows.remove(at: inserted)
    #expect(block.type == component.type)
    if block.type == "heading" { #expect(block.attrs?.level == Int(component.query.suffix(1))) }
    var preserved = old
    if empty { preserved.remove(at: line) }
    #expect(rows == preserved)
    try checkHistory(v, before: before)
  }

  @Test(arguments: samples, [Style.bold, .italic, .underline, .strike, .highlight, .code])
  func selectedText(_ sample: String, _ style: Style) throws {
    let v = editor("앞 " + sample + " 뒤")
    let before = try #require(v.document)
    let range = (v.string as NSString).range(of: sample)
    v.setSelectedRange(range)
    v.format(style)
    #expect(v.string == before.plain)
    let spans = try #require(v.document?.content?.first?.content)
    try #require(spans.count == 3)
    #expect(spans[0].marks == nil && spans[2].marks == nil)
    #expect(spans[1].text == sample)
    #expect(spans[1].marks?.first?.type == String(describing: style))
    try checkHistory(v, before: before)
    v.setSelectedRange(range)
    v.format(style)
    #expect(v.document == before)
  }

  @Test(arguments: ["https:", "https://host", "file:", "path", "user", "한글", "🌱", "a.b", "2027", "x=", "name_", "👩‍💻", "🇰🇷", ".", "a-b"], ["/", "@"])
  func literalTrigger(_ prefix: String, _ trigger: String) {
    let v = editor(prefix)
    v.setSelectedRange(NSRange(location: prefix.utf16.count, length: 0))
    type(trigger, v)
    #expect(v.insertionMenu == nil)
    #expect(v.string == prefix + trigger)
  }

  @Test(arguments: ["", " ", "끝 ", "줄\n", "🌱 ", "시작\n\n", "\t", "전각　"], ["escape", "cancel", "backspace", "move", "path"])
  func dismiss(_ prefix: String, _ action: String) throws {
    let v = editor(prefix)
    v.setSelectedRange(NSRange(location: prefix.utf16.count, length: 0))
    type("/", v)
    try #require(v.insertionMenu != nil)
    var suffix = "/"
    switch action {
    case "escape": type("/", v)
    case "cancel": v.cancelOperation(nil)
    case "backspace": v.deleteBackward(nil); suffix = ""
    case "move": v.setSelectedRange(NSRange(location: 0, length: 0))
    default: type("tmp/file", v); suffix = "/tmp/file"
    }
    #expect(v.insertionMenu == nil)
    #expect(v.string == prefix + suffix)
  }

  @Test(arguments: samples, ["", "메모 ", "두 줄\n", "🧑🏽‍💻 "])
  func referenceRoundTrip(_ title: String, _ prefix: String) throws {
    let id = UUID()
    let source = prefix + "@검색 뒤"
    let session = try TreeEditor(document: DocumentNode.importing(source).json)
    let start = UInt32(prefix.utf16.count)
    let result = try session.command(action: "component:reference", start: start, end: start + 3,
                                     value: id.uuidString + "\n" + title)
    #expect(result.text == prefix + "@" + title + " 뒤")
    let reopened = try TreeEditor(document: result.document).snapshot()
    let link = try #require(reopened.runs.first(where: { $0.style == "link" }))
    #expect(link.start == start && link.end == start + 1 + UInt32(title.utf16.count))
    #expect(link.value == "inkblot://note/" + id.uuidString.lowercased())
    let undo = try session.command(action: "undo", start: 0, end: 0, value: "")
    #expect(undo.text == source)
    let redo = try session.command(action: "redo", start: 0, end: 0, value: "")
    #expect(redo.document == result.document)
  }
}

extension ComponentTests {
  @Test(arguments: blocks, ["|시작", "중간|문장", "마지막🌱|", "A👩🏽‍💻|가나다"])
  func toolbarWithoutSelection(_ component: BlockCase, _ text: String) throws {
    let parts = text.components(separatedBy: "|")
    let v = editor("위\n" + parts.joined() + "\n아래", width: 380)
    v.setSelectedRange(NSRange(location: 2 + parts[0].utf16.count, length: 0))
    v.run(component.action)
    let result = try #require(v.document?.content)
    try #require(result.count == 4)
    #expect(result[1].plainTextForTest == parts.joined())
    #expect(result[2].type == component.type)
    #expect(result[3].plainTextForTest == "아래")
    #expect(v.selectedRange().location == parts.joined().utf16.count + 3)
  }

  @Test(arguments: blocks)
  func readOnly(_ component: BlockCase) {
    let v = editor("잠긴 메모")
    let before = v.document
    v.isEditable = false
    v.run(component.action)
    #expect(v.document == before)
    #expect(v.insertionMenu == nil)
  }

  @Test(arguments: ["swift", "py", "ts", "kotlin", "bash", "sql", "json", "md"], ["/", "@"])
  func literalInCode(_ language: String, _ trigger: String) {
    let v = editor("```" + language + "\nexample \n```")
    v.setSelectedRange(NSRange(location: v.string.utf16.count, length: 0))
    type(trigger + trigger, v)
    #expect(v.string == "example " + trigger + trigger)
    #expect(v.insertionMenu == nil)
    #expect(v.headers.count == 1)
  }

  @Test(arguments: ["표", "코드", "제목", "인용", "본문", "체크", "머리말", "번호"])
  func composedSearch(_ query: String) throws {
    let v = editor("")
    type("/", v)
    let none = NSRange(location: NSNotFound, length: 0)
    let marked = NSRange(location: 1, length: 0)
    for ch in query {
      let before = v.document
      v.setMarkedText(String(ch), selectedRange: marked, replacementRange: none)
      #expect(v.document == before)
      v.insertText(String(ch), replacementRange: none)
    }
    let choice = try #require(v.insertionMenu?.current)
    #expect(choice.detail.hasPrefix(query))
    #expect(v.document?.plain == "/" + query)
    v.choose(choice)
    #expect(!v.string.contains("/"))
  }

  @Test(arguments: ["", "내 메모 ", "참조 🌳 "])
  func noteIdentity(_ prefix: String) throws {
    var library = Library()
    let folder = library.folders[0].id
    let name = prefix + "자료"
    let a = Note(folder: folder, body: name)
    let b = Note(folder: folder, body: name)
    let selfNote = Note(folder: folder, body: name)
    let trash = Note(folder: folder, body: name, deleted: Date())
    library.notes = [a, b, selfNote, trash]
    let hits = InsertChoice.notes(name, in: library, excluding: selfNote.id)
    #expect(hits.count == 2)
    #expect(Set(hits.compactMap(\.target)) == [a.id, b.id])
    #expect(InsertChoice.notes("검색 결과 없음", in: library, excluding: nil).isEmpty)
  }

  @Test(arguments: ["task", "table", "codeBlock", "title", "quote", "bullet", "number"])
  func sqliteReopen(_ action: String) throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "inkblot-v2.db")
    let v = editor("원본 🌱\n마지막 문장")
    let offset = v.string.utf16.count
    v.setSelectedRange(NSRange(location: offset, length: 0))
    v.run(action)
    type("한글", v)
    var library = Library()
    var note = Note(folder: library.folders[0].id, body: "")
    note.document = try #require(v.document)
    library.notes = [note]
    try library.write(url)
    let reopened = try Library.read(url)
    let persisted = try #require(reopened.notes.first)
    #expect(persisted.id == note.id)
    #expect(persisted.document == note.document)
    #expect(persisted.document.plain.hasPrefix("원본 🌱\n마지막 문장\n한글"))
    #expect(persisted.document.content?.count == 3)
  }
}

private extension DocumentNode {
  var plainTextForTest: String { content?.compactMap(\.text).joined() ?? "" }
}
