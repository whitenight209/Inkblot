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
