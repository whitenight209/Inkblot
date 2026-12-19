import Foundation
import Testing

@testable import Inkblot

@MainActor struct PublicationTests {
  func fixture() -> (Store, Note, Note) {
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString).appending(
      path: "Library.json")
    let store = Store(url: url)
    let folder = store.db.folders[0].id
    let a = Note(
      folder: folder, body: "한글 🌿", attachments: [Attachment(name: "파일", data: Data([0, 2, 4]))])
    let b = Note(folder: folder, body: "다른 초안")
    store.db.notes = [a, b]
    return (store, a, b)
  }
  @Test func independenceAndResume() throws {
    let (s, a, b) = fixture()
    let changed = try s.transition(a.id, from: .draft)
    #expect(changed && !s.dirty)
    let reopened = Store(url: s.url)
    #expect(reopened.db.notes.map(\.status) == [.published, .draft])
    #expect(reopened.db.notes[0].updated == a.updated)
    #expect(reopened.db.notes[0].attachments == a.attachments)
    let ignored = try reopened.transition(a.id, from: .draft)
    #expect(!ignored)
    let denied = reopened.editContent(a.id) { n in
      n.body = "덮어쓰기"
      n.attachments = []
    }
    #expect(!denied && !reopened.dirty)
    let allowed = reopened.editContent(b.id) { $0.body += " 수정" }
    #expect(allowed)
    try reopened.transition(a.id, from: .published)
    let saved = try Library.read(s.url)
    #expect(saved.notes[0] == a)
    #expect(saved.notes[1].body == "다른 초안 수정")
    #expect(saved.notes.allSatisfy { $0.canEdit })
  }
  @Test func trashedStatus() throws {
    let (s, a, _) = fixture()
    try s.transition(a.id, from: .draft)
    s.db.notes[0].deleted = Date()
    let blocked = try s.transition(a.id, from: .published)
    #expect(!blocked && !s.db.notes[0].canEdit)
    s.db.notes[0].deleted = nil
    s.save()
    #expect(try Library.read(s.url).notes[0].status == .published)
  }
  @Test func writeFailure() throws {
    let (s, a, _) = fixture()
    // A directory in place of the file forces atomic replacement to fail.
    try FileManager.default.createDirectory(at: s.url, withIntermediateDirectories: true)
    #expect(throws: Error.self) { try s.transition(a.id, from: .draft) }
    #expect(s.db.notes[0] == a && s.dirty)
  }
  @Test func publishedBlocks() throws {
    var grid = ComplexGrid()
    _ = grid.merge(.init(row: 0, col: 0, down: 2, across: 2))
    let (s, a, _) = fixture()
    let source = [
      "| 첫째 | 둘째 |", "| --- | --- |", "| A | B |",
      Embed(kind: .grid, title: "복합 표", grid: grid).source,
      "[테스트](https://example.com)", "[영상](https://youtu.be/abcdefghijk)",
      "![동영상](inkblot-video:\(UUID().uuidString).mov)", "- [x] 보존",
    ].joined(separator: "\n")
    s.editContent(a.id) { $0.body = source }
    try s.transition(a.id, from: .draft)
    let n = try Library.read(s.url).notes[0]
    #expect(!n.canEdit && n.body == source && n.attachments == a.attachments)
    let blocks = Block.parse(n.body)
    #expect(blocks.first?.kind == .table)
    let embeds = blocks.compactMap { Embed.parse($0.source) }
    #expect(embeds.map(\.kind) == [.grid, .link, .youtube, .video])
    #expect(embeds.first?.grid == grid)
  }
}
