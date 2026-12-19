import AppKit
import Testing

@testable import Inkblot

@MainActor struct DocumentWorkTests {
  @Test func parsingUsesWorker() async throws {
    let source =
      "# 메모🙂\n- [x] 확인\n|a|b|\n|---|---|\n|1|2|\n[link](https://example.org)\n```swift\n# literal\n```"
    let value = await DocumentWork.run {
      (Thread.isMainThread, PreparedBody(source), PreparedPreview(source))
    }
    let (main, body, preview) = try #require(value)
    #expect(!main)
    #expect(body.document.source == source)
    #expect(body.document.visible == RichDocument(source).visible)
    #expect(preview.blocks.map(\.source) == Block.parse(source).map(\.source))
    #expect(preview.outline == OutlineEntry.entries(source))
    #expect(DocumentVersion(source: "é") != DocumentVersion(source: "e\u{301}"))
  }

  @Test func latestEditWins() async throws {
    let controller = TextController()
    let editor = RichView(frame: NSRect(x: 0, y: 0, width: 500, height: 300))
    editor.configure()
    controller.view = editor
    editor.open(String(repeating: "## 오래된 메모\n", count: 3000), size: 15, controller: controller)
    #expect(editor.preparing && !editor.isEditable)
    editor.open("## 제목🙂", size: 17, controller: controller)
    for _ in 0..<100 where editor.preparing { try await Task.sleep(for: .milliseconds(10)) }
    #expect(!editor.preparing && editor.isEditable)
    #expect(editor.string == "제목🙂")
    editor.insertText("새 ", replacementRange: NSRange(location: 0, length: 0))
    try await Task.sleep(for: .milliseconds(70))
    #expect(editor.document.source == "## 새 제목🙂")
    editor.undo(nil)
    #expect(editor.document.source == "## 제목🙂")
    editor.open("old", size: 17, controller: controller)
    editor.open("", size: 17, controller: controller)
    #expect(editor.isEditable && !editor.preparing)
    editor.insertText("즉시 입력", replacementRange: NSRange(location: 0, length: 0))
    try await Task.sleep(for: .milliseconds(30))
    #expect(editor.string == "즉시 입력")
    #expect(editor.document.source == "# 즉시 입력")
  }

  @Test func cancellation() async {
    let task = Task {
      await DocumentWork.run {
        Thread.sleep(forTimeInterval: 0.03)
        return 42
      }
    }
    task.cancel()
    let value = await task.value
    #expect(value == nil)
  }

  @Test func searchAndStartup() async throws {
    var db = Library()
    let id = db.folders[0].id
    db.notes = [
      Note(folder: id, body: "김치 한글", pinned: true), Note(folder: id, body: "한글 김치"),
      Note(folder: id, body: "김치 한글", deleted: Date()),
    ]
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appending(path: "Library.json")
    try db.write(url)
    let store = await Store.open(url)
    #expect(store.loaded && !store.dirty)
    let notes = store.db.notes
    for trash in [true, false] {
      let request = SearchRequest(
        query: "김치 한글", trash: trash, alphabetical: true, revision: store.revision)
      let ids = await DocumentWork.run { request.matches(notes) }
      let hits = store.listings.matching(try #require(ids), trash: trash)
      #expect(
        hits == store.db.matches(trash ? .trash : .all, query: request.query, alphabetical: true))
    }
  }
}

extension DocumentWorkTests {
  @Test func cachedProjectionIsIsolated() async {
    let cache = BodyCache()
    await cache.warm("## é🙂")
    #expect(cache.lookup("## é🙂")?.visible == "é🙂")
    #expect(cache.lookup("## e\u{301}🙂") == nil)
    #expect(cache.lookup("## é🙂!") == nil)
    let huge = String(repeating: "글", count: 9000)
    await cache.warm(huge)
    #expect(cache.lookup(huge) == nil)
  }
}
