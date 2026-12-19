import Foundation
import Testing

@testable import Inkblot

@MainActor struct NoteListIndexTests {
  @Test func indexTracksChanges() throws {
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString).appending(
      path: "Library.json")
    let store = Store(url: url)
    defer {
      store.save()
      try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
    let a = store.db.folders[0].id
    let b = Folder(name: "하위", parent: a)
    let smart = Smart(name: "검사", query: "#할일", conditions: [.task])
    store.db.folders.append(b)
    store.db.smart = [smart]
    let first = Note(folder: a, body: "# 항목 10\n\n- [ ] #할일\n두 줄\n셋\n끝", pinned: true)
    let child = Note(
      folder: b.id, body: "항목 2",
      attachments: [Attachment(name: "file", data: Data(), recognized: "글자")])
    store.db.notes = [
      first, child, Note(folder: a, body: "항목 1"),
      Note(folder: b.id, body: "휴지통 #삭제", deleted: Date()),
    ]
    func compare() {
      let db = store.db
      let index = store.listings
      let scopes: [Scope] = [
        .all, .trash, .folder(a), .folder(b.id), .smart(smart.id), .tag("할일"), .tag("수정"),
      ]
      for scope in scopes {
        #expect(index.count(scope) == db.matches(scope).count)
        for query in ["", "글자", "항목 2", "휴지통"] {
          for alpha in [false, true] {
            let rows = index.results(scope, query: query, alphabetical: alpha)
            #expect(rows == db.matches(scope, query: query, alphabetical: alpha))
          }
        }
      }
    }
    compare()
    #expect(store.listings.tags == ["할일"])
    #expect(store.listings.lines(for: first).count == 4)
    store.db.notes[0].body = "# 수정됨\n- [x] #수정"
    #expect(store.listings.lines(for: store.db.notes[0]).first == "수정됨")
    store.db.notes[0].pinned = false
    store.db.notes[0].folder = b.id
    store.db.notes[1].attachments[0].recognized = "갱신"
    compare()
    store.db.smart[0].conditions = [.done]
    store.db.smart[0].query = "#수정"
    compare()
    store.db.notes[0].deleted = Date()
    compare()
    store.db.notes[0].deleted = nil
    try store.transition(first.id, from: .draft)
    compare()
    store.db.notes.removeFirst()
    compare()
    #expect(store.listings.tags.isEmpty)
  }
  @Test func midnight() {
    var db = Library()
    let now = Date()
    let smart = Smart(name: "오늘", query: "", conditions: [.today])
    db.smart = [smart]
    db.notes = [Note(folder: db.folders[0].id, body: "날짜", updated: now)]
    let index = NoteListIndex()
    index.refresh(db, now: now)
    #expect(index.count(.smart(smart.id)) == 1)
    index.refresh(db, now: Calendar.current.date(byAdding: .day, value: 1, to: now)!)
    #expect(index.count(.smart(smart.id)) == 0)
  }
}

extension NoteListIndexTests {
  @Test func tagBoundaries() {
    for text in [
      "## 제목\n#한글 #ABC #7 #두_줄 #안-녕", "abc#붙음 #안됨. ##두개 #",
      "\t#e\u{301} #☀️\r\n#태그 #️⃣ #123🙂", "#첫째\u{3000}#마지막", "#a#b #a #b",
    ] {
      let legacy = Set(
        text.split(whereSeparator: \.isWhitespace).compactMap { word -> String? in
          guard word.first == "#", word.count > 1,
            word.dropFirst().allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" })
          else { return nil }
          return String(word.dropFirst())
        })
      #expect(Note(folder: UUID(), body: text).tags == legacy)
    }
  }
}

extension NoteListIndexTests {
  @Test func sectionReuse() {
    var db = Library()
    let f = UUID()
    db.notes = [Note(folder: f, body: "one"), Note(folder: f, body: "two")]
    let index = NoteListIndex()
    var calls = 0
    func groups(_ query: String) -> [NoteListIndex.Section] {
      index.refresh(db)
      let notes = index.results(.all, query: query, alphabetical: false)
      return index.sections(for: notes.prefix(80)) { n in
        calls += 1
        return n.pinned ? "pin" : "normal"
      }
    }
    #expect(groups("one").first?.notes.first?.body == "one")
    #expect(groups("one").count == 1 && calls == 1)
    #expect(groups("two").first?.notes.first?.body == "two")
    db.notes[1].pinned = true
    index.invalidate()
    #expect(groups("two").first?.name == "pin")
  }
}
