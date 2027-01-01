import Foundation
import Testing

@testable import Inkblot

struct TagTests {
  @Test(arguments: 0..<7, [false, true])
  func inheritance(depth: Int, withExtra: Bool) throws {
    var db = Library()
    db.folders[0].defaultTags = ["top", "#공통"]
    var parent = db.folders[0].id
    var expected = ["top", "공통"]
    for i in 0..<depth {
      let f = Folder(name: "level-\(i)", parent: parent, defaultTags: ["공통", "개발_\(i)"])
      db.folders.insert(f, at: 1)
      parent = f.id
      expected.append("개발_\(i)")
    }
    db.folders.append(Folder(name: "other", parent: db.folders[0].id, defaultTags: ["private"]))
    if withExtra { expected.append("macOS") }
    let note = try db.newNote(in: parent, extra: withExtra ? ["#공통", "macOS", "top"] : [])
    #expect(note.assignedTags == expected)
    #expect(note.document.plain.isEmpty)
    #expect(note.title == "새로운 메모")
    db.notes = [note]
    db.folders[0].defaultTags = nil
    #expect(db.notes[0].assignedTags == expected)
    #expect(try !db.newNote(in: parent).tags.contains("top"))
    db.notes[0].assignedTags = nil
    #expect(try Library.fromCore(db.coreJSON()).notes[0].tags.isEmpty)
  }

  @Test(arguments: ["json", "db"])
  func persistence(ext: String) throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appending(path: "library." + ext)
    var db = Library()
    let id = db.folders[0].id
    db.notes = [Note(folder: id, body: "제목\n#기존")]
    let base = db
    try base.write(url)
    db.folders[0].defaultTags = ["개발"]
    db.notes.append(try db.newNote(in: id, body: "문서"))
    try db.write(url)
    #expect(try Library.read(url) == db)
    if ext == "db" {
      #expect(try searchNotes(path: url.path, query: "#개발") == [db.notes[1].id.uuidString])
    }
    #expect(db.notes[0].tags == ["기존"])
    #expect(try base.merging(db, since: base) == db)
    let delta = try makeDelta(library: db.coreJSON(), base: base.coreJSON())
    #expect(try Library.fromCore(applyDelta(payload: delta, base: base.coreJSON())) == db)
    var changed = db
    changed.notes[1].assignedTags = nil
    try changed.write(url)
    #expect(try Library.read(url) == changed)
    if ext == "db" {
      #expect(try searchNotes(path: url.path, query: "#개발").isEmpty)
    }
    let removal = try makeDelta(library: changed.coreJSON(), base: db.coreJSON())
    #expect(try Library.fromCore(applyDelta(payload: removal, base: db.coreJSON())) == changed)
    var remote = db
    remote.folders[0].defaultTags = ["updated"]
    let merged = try remote.merging(changed, since: db)
    #expect(merged.notes[1].tags.isEmpty)
    #expect(try merged.newNote(in: id).tags == ["updated"])
  }

  @Test(arguments: [false, true], [false, true])
  func operations(empty: Bool, batch: Bool) throws {
    var db = Library()
    let id = db.folders[0].id
    let folder = Folder(name: "folder", defaultTags: ["future"])
    db.folders.append(folder)
    let tags = empty ? [] : ["tag"]
    let note = try db.newNote(in: id, extra: tags)
    db.notes = [
      try note.applying(.pin).applying(.publish).applying(.draft).applying(.trash).applying(
        .restore)
    ]
    if batch {
      db = try Library.fromCore(
        editSelection(
          library: db.coreJSON(), ids: [note.id.uuidString], inTrash: false,
          folder: folder.id.uuidString))
    } else {
      db.notes[0] = try db.notes[0].applying(.move, folder: folder.id)
    }
    #expect(db.notes[0].folder == folder.id)
    #expect(db.notes[0].tags == Set(tags))
    db.removeFolder(folder.id)
    #expect(db.notes[0].folder == id)
    #expect(db.notes[0].tags == Set(tags))
  }

  @Test(arguments: [false, true], [false, true])
  func filter(any: Bool, alpha: Bool) throws {
    var db = Library()
    let folder = db.folders[0].id
    db.notes = [
      try db.newNote(in: folder, body: "first #공통", extra: ["macOS", "공통"]),
      try db.newNote(in: folder, body: "second", extra: ["macOS"]),
      Note(folder: folder, body: "third #공통"),
      Note(folder: folder, body: "fourth #macOS #공통", deleted: Date()),
    ]
    let smart = Smart(name: "saved", query: "#macOS #공통", any: any)
    db.smart = [smart]
    let filter = Scope.tags(["macOS", "공통"], any: any)
    let index = NoteListIndex()
    index.refresh(db)
    #expect(index.count(.tag("공통")) == 2)
    #expect(index.count(filter) == (any ? 3 : 1))
    #expect(
      index.results(filter, query: "", alphabetical: alpha)
        == db.matches(.smart(smart.id), alphabetical: alpha))
    #expect(
      db.matches(filter, alphabetical: alpha) == db.matches(.smart(smart.id), alphabetical: alpha))
    let request = SearchRequest(query: "#macOS", trash: false, alphabetical: alpha, revision: 0)
    #expect(Set(request.matches(db.notes)) == Set(db.notes.prefix(2).map(\.id)))
    db.notes[0].assignedTags = nil
    index.invalidate()
    index.refresh(db)
    #expect(index.count(.tag("macOS")) == 1)
    #expect(index.count(filter) == (any ? 3 : 0))
  }
}
