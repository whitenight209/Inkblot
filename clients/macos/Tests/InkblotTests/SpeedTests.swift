import AppKit
import Testing

@testable import Inkblot

@MainActor struct SpeedTests {
  @Test func documentAndLibrary() throws {
    _ = NSApplication.shared
    func measure(_ name: String, _ body: () throws -> Void) rethrows {
      let start = ProcessInfo.processInfo.systemUptime
      try body()
      print("PERF", name, (ProcessInfo.processInfo.systemUptime - start) * 1000, "ms")
    }
    let v = RichView(frame: NSRect(x: 0, y: 0, width: 650, height: 540))
    v.configure()
    let body = (0..<600).map { i in
      i % 20 == 0 ? "## 제목 \(i)" : "일반 문단입니다. 한글과 이모지🌿를 함께 적는 예시 문장입니다. \(i)"
    }.joined(separator: "\n")
    measure("rich-open") { v.load(body, size: 15) }
    v.setSelectedRange(NSRange(location: v.document.rows[250].end, length: 0))
    measure("rich-6-keys") {
      for c in "abcdef" { v.insertText(String(c), replacementRange: v.selectedRange()) }
    }
    let expected = body.replacingOccurrences(of: " 250\n", with: " 250abcdef\n")
    #expect(v.document.source == expected)
    #expect(v.string == RichDocument(expected).visible)
    var db = Library()
    let sample = String(body.prefix(850))
    for i in 0..<500 {
      db.notes.append(Note(folder: db.folders[0].id, body: "# 항목 \(500-i)\n\(sample)\n #태그"))
    }
    measure("title-sort") { #expect(db.matches(.all, alphabetical: true).count == 500) }
    measure("search") { #expect(db.matches(.all, query: "한글 이모지").count == 500) }
    measure("tags") { #expect(db.notes.flatMap(\.tags).count == 500) }
    measure("task-detection") {
      #expect(!db.notes.contains { (try? documentContains(document: $0.document.json, feature: "task")) == true })
    }
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString).appending(
      path: "Library.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    db.notes[0].attachments = [
      Attachment(name: "fixture", data: Data(repeating: 23, count: 4_000_000))
    ]
    try measure("encode-save") { try db.write(url) }
    try measure("read") {
      let loaded = try Library.read(url)
      #expect(loaded.notes.count == 500)
    }
  }
}

extension SpeedTests {
  @Test func pendingWriteCannotRevertNewerChanges() async throws {
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString).appending(
      path: "Library.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = await Store.open(url)
    let note = Note(
      folder: store.db.folders[0].id, body: "old",
      attachments: [Attachment(name: "data", data: Data(repeating: 7, count: 2_000_000))])
    store.db.notes.append(note)
    store.autosave()
    store.db.notes[0].body = "최신 문서"
    try store.transition(note.id, from: .draft)
    let published = try Library.read(url)
    #expect(published.notes.first?.body == "최신 문서")
    #expect(published.notes.first?.status == .published)
    try store.transition(note.id, from: .published)
    store.db.notes[0].body = "중간"
    store.autosave()
    store.db.notes[0].body = "마지막🙂"
    store.save()
    await Task.yield()
    let reloaded = await Store.open(url)
    #expect(reloaded.loaded && !store.dirty)
    #expect(reloaded.db.notes == store.db.notes)
    #expect(reloaded.db.notes.first?.body == "마지막🙂")
  }
  @Test func failedBackgroundSave() async throws {
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString).appending(
      path: "Library.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = Store(url: url)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    store.db.notes.append(Note(folder: store.db.folders[0].id, body: "retry"))
    store.autosave()
    for _ in 0..<100 {
      if !store.error.isEmpty { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(store.dirty && !store.error.isEmpty)
    try FileManager.default.removeItem(at: url)
    store.save()
    #expect(!store.dirty && store.error.isEmpty)
    let data = try Library.read(url)
    #expect(data.notes.first?.body == "retry")
  }
  @Test func singleLineMatchesFullProjection() {
    let suite = LiveMarkdownTests()
    let text = "# 제목\n문단\n- [ ] 한글🙂\n**strong**\n|A|B|\n|---|---|\n|a|b|\n```\nplain\n```\nlast"
    for replacement in [
      "글", "**굵게**", "👩🏽‍💻", "## ", "> ", "---", "```", "|", "- [x] ", "first\nsecond",
    ] {
      let v = suite.editor(text)
      let pos = v.document.rows[1].start
      let r = NSRange(location: pos, length: 2)
      v.setSelectedRange(r)
      v.insertText(replacement, replacementRange: r)
      let expected = RichDocument(v.document.source)
      #expect(v.string == expected.visible)
      #expect(v.document.rows.map(\.start) == expected.rows.map(\.start))
      #expect(v.document.display(15).isEqual(to: expected.display(15)))
      v.undo(nil)
      #expect(v.document.source == text && v.selectedRange() == r)
    }
  }
}

extension SpeedTests {
  @Test func consecutivePlainRows() {
    let doc = RichDocument("# 제목\n한글🙂\nplain\n\n**굵게**\n- [x] 확인\n마지막\n")
    let all = doc.display(15)
    #expect(all.string == doc.visible)
    for i in doc.rows.indices {
      let row = doc.rows[i]
      let single = doc.display(15, only: i)
      #expect(
        all.attributedSubstring(from: NSRange(location: row.start, length: single.length)).isEqual(
          to: single))
      for offset in row.start...row.end { #expect(doc.index(offset) == i) }
    }
    #expect(doc.index(-1) == 0)
    #expect(doc.index(doc.length + 1) == doc.rows.count - 1)
  }
}
