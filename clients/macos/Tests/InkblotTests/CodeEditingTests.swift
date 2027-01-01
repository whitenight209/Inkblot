import Foundation
import Testing

@testable import Inkblot

struct CodeEditingTests {
  static let following = [
    "", "\n", "\n\n", "\n다음 문단", "\n# 제목", "\n- [ ] 다음",
    "\n| a | b |\n| --- | --- |\n| x | y |", "\n```python\npass\n```",
  ]

  @Test(arguments: Embed.languages, following)
  func newlineBeforeSibling(language: String, tail: String) throws {
    let fence = "```"
    let source = "한글 🌱\n\(fence)\(language)\nlet x = 1\n\(fence)" + tail
    let original = DocumentNode.importing(source)
    let engine = try TreeEditor(document: original.json)
    let start = try #require(engine.snapshot().runs.first { $0.style == "codeBlock" }?.end)
    let next = try engine.command(action: "codeNewline", start: start, end: start, value: "")
    var expected = original
    expected.content?[1].content?[0].text = "let x = 1\n"
    #expect(try DocumentNode.decode(next.document) == expected)
    #expect(next.caret == start + 1)
    let typed = try engine.command(
      action: "codeReplace", start: next.caret, end: next.caret, value: "한글🌱\n\n둘째")
    expected.content?[1].content?[0].text = "let x = 1\n한글🌱\n\n둘째"
    #expect(try DocumentNode.decode(typed.document) == expected)
    #expect(
      try engine.command(action: "undo", start: 0, end: 0, value: "").document == next.document)
    #expect(
      try engine.command(action: "redo", start: 0, end: 0, value: "").document == typed.document)
    #expect(try TreeEditor(document: typed.document).snapshot().text == typed.text)
  }

  @Test func sqlitePreservesCodeAndTags() throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "test.db")
    var db = Library()
    db.folders[0].defaultTags = ["코드"]
    let fence = "```"
    var note = try db.newNote(in: db.folders[0].id, body: "\(fence)rust\n{}\n\(fence)\n아래")
    let engine = try TreeEditor(document: note.document.json)
    let frame = try engine.command(action: "codeNewline", start: 1, end: 1, value: "")
    note.document = try DocumentNode.decode(frame.document)
    db.notes = [note]
    try db.write(file)
    let restored = try #require(Library.read(file).notes.first)
    #expect(restored.document.plain == "{\n}\n아래")
    #expect(restored.document.content?.first?.attrs?.language == "rust")
    #expect(restored.tags == ["코드"])
    #expect(restored == note)
  }
}
