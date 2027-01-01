import AppKit
import Testing
@testable import Inkblot

@Suite(.serialized) @MainActor
struct SmartLinkTests {
  @Test(arguments: ["youtu.be/abcdefghijk", "www.youtube.com/watch?v=abcdefghijk",
    "m.youtube.com/shorts/abcdefghijk", "youtube.com/live/abcdefghijk", "www.youtube-nocookie.com/embed/abcdefghijk"])
  func videoURLs(_ path: String) throws {
    let item = Embed(kind: .youtube, title: "", address: "https://" + path)
    let request = try #require(item.playerRequest)
    #expect(request.url?.host == "www.youtube-nocookie.com")
    #expect(request.url?.path == "/embed/abcdefghijk")
    #expect(request.value(forHTTPHeaderField: "Referer")?.hasPrefix("https://") == true)
  }

  @Test(arguments: ["youtube.com.example.org/watch?v=abcdefghijk", "youtu.be/tooShort", "example.org/abcdefghijk"])
  func notYouTube(_ path: String) {
    #expect(Embed(kind: .youtube, title: "", address: "https://" + path).playerRequest == nil)
  }

  @Test func timestamp() {
    let embed = Embed(kind: .youtube, title: "", address: "https://youtu.be/abcdefghijk?t=1m23s")
    #expect(embed.playerRequest?.url?.query?.contains("start=83") == true)
  }

  @Test(arguments: ["card", "inline", "url"])
  func smartLinkSQLite(_ mode: String) throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "inkblot-v2.db")
    var library = Library()
    var note = Note(folder: library.folders[0].id, body: "안녕 🌱\n")
    let editor = try TreeEditor(document: note.document.json)
    let url = "https://example.org/doc"
    let spec = try JSONEncoder().encode(["display":mode, "href":url])
    let frame = try editor.command(action: "pasteLink", start: 6, end: 6, value: String(decoding: spec, as: UTF8.self))
    note.document = try DocumentNode.decode(frame.document)
    library.notes = [note]
    try library.write(file)
    let stored = try #require(Library.read(file).notes.first)
    #expect(stored.document == note.document)
    #expect(stored.body.contains(url))
    #expect(!stored.body.contains("\u{fffc}"))
    let snapshot = try TreeEditor(document: stored.document.json).snapshot()
    #expect(EditorLink.links(snapshot).first?.display.rawValue == mode)
    #expect(snapshot.text == frame.text)
  }
}
