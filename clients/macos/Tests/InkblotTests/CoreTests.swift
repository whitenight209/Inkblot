import Foundation
import Testing
@testable import Inkblot

struct CoreTests {
  @Test func migrateAndReopen() throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let legacy = dir.appending(path: "Library.json")
    let file = dir.appending(path: "inkblot.db")
    var lib = Library()
    let body = "# 제목 🌱\r\n- [x] 한글\n**서식**\n\n| A | B |\n| --- | --- |\n"
    let note = Note(folder: lib.folders[0].id, body: body, attachments: [Attachment(name: "a",data: Data([1,2]))])
    lib.notes = [note]
    try lib.write(legacy)
    let backup = try Data(contentsOf: legacy)
    #expect(try Library.read(file) == lib)
    #expect(try searchNotes(path: file.path, query: "한글") == [note.id.uuidString])
    #expect(try documentMarkdown(document: markdownDocument(source: body)) == body)
    lib.notes[0].body = "다음"
    try lib.write(file)
    #expect(try Library.read(file) == lib)
    #expect(try searchNotes(path: file.path, query: "한글").isEmpty)
    #expect(try Data(contentsOf: legacy) == backup)
    #expect(throws: Error.self) { try saveLibrary(path: file.path, library: "{}", state: nil) }
    #expect(try Library.read(file) == lib)
  }
}
