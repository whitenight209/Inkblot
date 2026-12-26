import Foundation
import Testing

@testable import Inkblot

struct SyncTests {
  @Test func preferences() throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let fm = FileManager.default
    defer { try? fm.removeItem(at: root) }
    let endpoint = URL(string: "https://example.com/notes")!
    let token = UUID().uuidString
    try SyncConfig(endpoint: endpoint, token: token, enabled: nil).write(root)
    #expect(try SyncConfig.read(root)?.active == true)
    try SyncConfig(endpoint: endpoint, token: token, enabled: false).write(root)
    let saved = try #require(try SyncConfig.read(root))
    #expect(!saved.active && saved.endpoint == endpoint && saved.token == token)
    let attrs = try fm.attributesOfItem(atPath: root.appending(path: "Sync.json").path)
    #expect(attrs[.posixPermissions] as? Int == 0o600)
  }

  @Test func merge() throws {
    var base = Library()
    let folder = base.folders[0].id
    base.notes = ["A", "B", "C", "D"].map { Note(folder: folder, body: $0) }
    var local = base
    var remote = base
    local.notes[0].body = "local"
    remote.notes[0].body = "remote"
    local.notes[1].pinned = true
    remote.notes[2].deleted = Date()
    remote.notes.removeLast()
    let result = try remote.merging(local, since: base)
    #expect(result.notes.map(\.body) == ["remote", "충돌 사본\nlocal", "B", "C"])
    #expect(result.notes[2].pinned)
    #expect(result.notes[3].deleted != nil)
    #expect(try remote.merging(result, since: remote) == result)
    let fresh = Library()
    let first = try fresh.merging(local, since: nil)
    #expect(first.folders == fresh.folders)
    #expect(first.notes.allSatisfy { $0.folder == fresh.folders[0].id })
  }

  @Test func serverRoundTrip() async throws {
    guard let token = ProcessInfo.processInfo.environment["INKBLOT_TEST_TOKEN"] else { return }
    let fm = FileManager.default
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? fm.removeItem(at: dir) }
    let root = dir.appending(path: "one")
    let other = dir.appending(path: "two")
    let endpoint = URL(string: "http://127.0.0.1:18787")!
    let a = try SyncClient(root: root, endpoint: endpoint, token: token)
    let b = try SyncClient(root: other, endpoint: endpoint, token: token)
    try await a.testConnection()
    let invalid = try SyncClient(root: root, endpoint: endpoint, token: UUID().uuidString)
    await #expect(throws: SyncClient.Failure.self) { try await invalid.testConnection() }
    #expect(try await b.pull(nil) == nil)
    var db = Library()
    let asset = UUID().uuidString
    let movie = UUID().uuidString + ".mov"
    let body =
      Embed(kind: .file, title: "테스트.txt", address: asset).source
      + "\n![영상](inkblot-video:\(movie))"
    db.notes = [
      Note(
        folder: db.folders[0].id, body: body,
        attachments: [Attachment(name: "첨부", data: Data([1, 2]))])
    ]
    #expect(db.mediaPaths == ["Assets/" + asset, "Videos/" + movie])
    for path in db.mediaPaths {
      let url = root.appending(path: path)
      try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(path.utf8).write(to: url)
    }
    try await a.transfer(db, remote: nil)
    let sent = try await a.push(db, over: nil)
    try await b.testConnection()
    let received = try await b.pull(nil)
    let state = try #require(received)
    #expect(state.library == db)
    try await b.transfer(state.library, remote: state.library)
    for path in db.mediaPaths {
      #expect(try Data(contentsOf: other.appending(path: path)) == Data(path.utf8))
    }
    try db.write(other.appending(path: "inkblot-v2.db"))
    try b.remember(state)
    #expect(try b.load()?.tag == sent.tag)
    let unchanged = try await b.pull(state)
    #expect(unchanged?.tag == sent.tag)
    db.notes[0].body = "변경"
    _ = try await b.push(db, over: state)
    await #expect(throws: SyncClient.Failure.self) {
      _ = try await a.push(sent.library, over: sent)
    }
    let updated = try await a.pull(sent)
    #expect(updated?.library == db)
    let dest = Folder(name: "하위", parent: db.folders[0].id)
    db.folders.append(dest)
    db.notes.append(Note(folder: db.folders[0].id, body: "둘째"))
    db.notes.append(Note(folder: db.folders[0].id, body: "남는 메모"))
    let ids = db.notes.prefix(2).map(\.id).map(\.uuidString)
    let initial = try await a.push(db, over: updated)
    let initialReply = try await b.pull(updated)
    var cursor = try #require(initialReply)
    #expect(cursor.tag == initial.tag)
    for (trash, folder) in [(false, Optional(dest.id.uuidString)), (false, nil), (true, nil)] {
      db = try Library.fromCore(editSelection(library: db.coreJSON(), ids: ids, inTrash: trash, folder: folder))
      let pushed = try await a.push(db, over: cursor)
      let reply = try await b.pull(cursor)
      cursor = try #require(reply)
      #expect(cursor.tag == pushed.tag)
      #expect(cursor.library == db)
    }
    #expect(cursor.library.notes.map(\.title) == ["남는 메모"])

  }
}
