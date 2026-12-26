import AppKit
import Foundation
import Testing
@testable import Inkblot

struct CoreTests {
  @Test func saveAndReopen() throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let legacy = dir.appending(path: "Library.json")
    let file = dir.appending(path: "inkblot-v2.db")
    var lib = Library()
    let body = "# 제목 🌱\r\n- [x] 한글\n**서식**\n\n| A | B |\n| --- | --- |\n"
    let note = Note(folder: lib.folders[0].id, body: body, attachments: [Attachment(name: "a",data: Data([1,2]))])
    lib.notes = [note]
    try lib.write(legacy)
    let backup = try Data(contentsOf: legacy)
    try lib.write(file)
    #expect(try Library.read(file) == lib)
    #expect(try searchNotes(path: file.path, query: "한글") == [note.id.uuidString])
    lib.notes[0].body = "다음"
    try lib.write(file)
    #expect(try Library.read(file) == lib)
    #expect(try searchNotes(path: file.path, query: "한글").isEmpty)
    #expect(try Data(contentsOf: legacy) == backup)
    #expect(throws: Error.self) { try saveLibrary(path: file.path, library: "{}", state: nil) }
    #expect(try Library.read(file) == lib)
  }
}

extension CoreTests {
  @Test @MainActor func nativeTreeEditor() throws {
    _ = NSApplication.shared
    let scroll = TreeTextView.scrollableTextView()
    let view = try #require(scroll.documentView as? TreeTextView)
    view.load(.importing(""), size: 16)
    view.string = "**한글🌱**"
    view.setSelectedRange(NSRange(location: 8, length: 0))
    view.textDidChange(Notification(name: NSText.didChangeNotification))
    view.setSelectedRange(NSRange(location: 2, length: 4))
    view.format(.bold)
    #expect(view.string == "**한글🌱**")
    let font = try #require(view.textStorage?.attribute(.font, at: 3, effectiveRange: nil) as? NSFont)
    #expect(font.fontDescriptor.symbolicTraits.contains(.bold))
    view.run("undo")
    view.run("undo")
    #expect(view.string.isEmpty)
    view.run("redo")
    #expect(view.string == "**한글🌱**")
  }
}

extension CoreTests {
  @Test @MainActor func multipleNotes() throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "inkblot-v2.db")
    var db = Library()
    let home = db.folders[0].id
    let dest = Folder(name: "이동", parent: home)
    db.folders.append(dest)
    db.notes = ["첫째", "둘째", "셋째"].map { Note(folder: home, body: $0) }
    let ids = db.notes.prefix(2).map(\.id).map(\.uuidString)
    let moved = try Library.fromCore(editSelection(library: db.coreJSON(), ids: ids,
                                                   inTrash: false, folder: dest.id.uuidString))
    #expect(moved.notes.map(\.folder) == [dest.id, dest.id, home])
    let trash = try Library.fromCore(editSelection(library: moved.coreJSON(), ids: ids,
                                                   inTrash: false, folder: nil))
    try trash.write(file)
    let saved = try Library.read(file)
    #expect(saved.matches(.trash).count == 2)
    #expect(saved.matches(.all) == [db.notes[2]])
    let purged = try Library.fromCore(editSelection(library: saved.coreJSON(), ids: ids,
                                                    inTrash: true, folder: nil))
    #expect(purged.notes == [db.notes[2]])
  }
}

extension CoreTests {
  @Test @MainActor func nativeListSelection() throws {
    _ = NSApplication.shared
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = Store(url: dir.appending(path: "inkblot-v2.db"))
    let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
    let workspace = Workspace(store, window)
    let folder = store.db.folders[0].id
    let dest = Folder(name: "모음")
    store.db.folders.append(dest)
    store.db.notes = (1...85).map { Note(folder: folder, body: "메모 \($0)") }
    workspace.selectFirst()
    let scroll = NativeNoteList.makeScroll()
    let table = try #require(scroll.documentView as? NotesTable)
    table.update(workspace.listing())
    table.selectAll(nil)
    #expect(workspace.batch.count == 85)
    table.selectRowIndexes(IndexSet([1, 2]), byExtendingSelection: false)
    let ids = workspace.batch
    #expect(ids.count == 2)
    table.update(workspace.listing())
    #expect(table.numberOfSelectedRows == 2)
    #expect(workspace.applySelection(ids, to: dest.id))
    #expect(Set(store.db.matches(.folder(dest.id)).map(\.id)) == ids)
    store.save()
  }
}
