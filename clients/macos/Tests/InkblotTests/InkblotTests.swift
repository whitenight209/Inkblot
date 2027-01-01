import Foundation
import AppKit
import Testing

@testable import Inkblot

struct InkblotTests {
  func temp() -> URL {
    URL.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "test.json")
  }
  @Test func search() {
    var db = Library()
    let f = db.folders[0].id
    db.notes = [
      Note(folder: f, body: "서울 #지도"), Note(folder: f, body: "서울 회의 #업무", pinned: true),
      Note(folder: f, body: "서울", deleted: Date()),
    ]
    #expect(db.matches(.all).first?.pinned == true)
    #expect(db.matches(.trash).count == 1)
    #expect(db.matches(.tag("지도")).count == 1)
    #expect(
      db.matches(.folder(UUID()), query: "회의 서울".decomposedStringWithCanonicalMapping).count == 1)
    let rule = Smart(name: "지도", query: "서울 #지도")
    db.smart.append(rule)
    #expect(db.matches(.smart(rule.id)).first?.id == db.notes.first?.id)
  }
  @Test func preserve() throws {
    let url = temp()
    var db = Library()
    let f = Folder(name: "임시")
    db.folders.append(f)
    db.notes = [
      Note(folder: f.id, body: "🏡 한글", attachments: [Attachment(name: "a", data: Data([1, 2]))]),
      Note(folder: f.id, deleted: Date()),
    ]
    try db.write(url)
    db.removeFolder(f.id)
    try db.write(url)
    let saved = try Library.read(url)
    #expect(saved.notes.count == 2)
    #expect(saved.notes.allSatisfy { $0.folder == db.folders[0].id })
    #expect(saved.notes[0].attachments[0].data == Data([1, 2]))
    #expect(saved.notes[0].body == "🏡 한글")
    #expect(saved.notes[1].deleted != nil)
  }
  @MainActor @Test func damaged() throws {
    let url = temp()
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("bad".utf8).write(to: url)
    let store = Store(url: url)
    #expect(!store.loaded)
    store.db = Library()
    store.save()
    #expect(try Data(contentsOf: url) == Data("bad".utf8))
  }
  @MainActor @Test func autosave() async throws {
    let url = temp()
    let s = Store(url: url)
    let f = s.db.folders[0].id
    s.db.notes.append(Note(folder: f, body: "첫째"))
    s.db.notes[0].body = "최종"
    // The writer posts its completion back to the main actor, shared by UI tests.
    let deadline = ContinuousClock.now + .seconds(4)
    while s.dirty && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(!s.dirty)
    #expect(Store(url: url).db.notes.first?.body == "최종")
  }
  @Test func parsing() {
    let blocks = Block.parse("제목\n```\n- [x] 코드\n```\n|a|b|\n|---|---|\n|1|2|\n- [ ] 할 일")
    #expect(blocks.map(\.id) == [0, 1, 4, 7])
    #expect(blocks[1].kind == .code)
    #expect(blocks[2].kind == .table)
    #expect(Markdown.toggled("가\n- [ ] 일", index: 1) == "가\n- [x] 일")
    #expect(Markdown.toggled("- [x] 일", index: 0) == "- [ ] 일")
    #expect(Markdown.continuation("  - [x] 일") == "  - [ ] ")
    #expect(Markdown.continuation("9. 문장") == "10. ")
    #expect(Markdown.continuation("- ") == "")
  }
  @MainActor @Test func appKit() {
    _ = NSApplication.shared
    let controller = TextController()
    let v = NSTextView()
    v.isRichText = false
    controller.view = v
    v.string = "🌿 메모"
    v.setSelectedRange((v.string as NSString).range(of: "메모"))
    controller.apply(.bold)
    #expect(v.string == "🌿 **메모**")
    controller.apply(.bold)
    #expect(v.string == "🌿 메모")
    controller.apply(.task)
    #expect(v.string == "- [ ] 🌿 메모")
    controller.apply(.heading)
    #expect(v.string == "## 🌿 메모")
  }
}

@Test @MainActor func splitSizing() {
  for total: CGFloat in [380, 480, 681, 998, 1300] {
    let half = (total - 1) / 2
    #expect(NotePanes.leftWidth(total: total, fraction: 0.5) == half)
    for fraction: CGFloat in [-1, 0, 0.1, 0.8, 1, 2] {
      let left = NotePanes.leftWidth(total: total, fraction: fraction)
      #expect(min(left, total - 1 - left) >= min(half, 240))
    }
  }
}
