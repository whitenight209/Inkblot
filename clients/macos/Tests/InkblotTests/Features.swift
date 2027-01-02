import AppKit
import Testing

@testable import Inkblot

struct FeatureTests {
  @Test func hierarchy() throws {
    var db = Library()
    let a = Folder(name: "A")
    let b = Folder(name: "B", parent: a.id)
    let c = Folder(name: "C", parent: b.id)
    db.folders += [a, b, c]
    db.notes = [Note(folder: c.id, body: "본문"), Note(folder: b.id, body: "직속")]
    #expect(db.path(c) == "A › B › C")
    #expect(db.descendantsList(hidden: [a.id]).count == 2)
    #expect({ !db.reparent(a.id, to: c.id) }())
    #expect({ !db.reparent(b.id, to: b.id) }())
    #expect({ !db.reparent(a.id, to: UUID()) }())
    db.removeFolder(b.id)
    #expect(db.ancestors(c.id) == [a])
    #expect(db.notes.first?.folder == c.id)
    #expect(db.notes.last?.folder == db.folders.first?.id)
    #expect({ db.reparent(c.id, to: nil) }())
    #expect(db.ancestors(c.id).isEmpty)
  }
  @Test func folderMigration() throws {
    var original = Library()
    let home = original.folders[0].id
    let id = UUID()
    original.notes = [Note(folder: home, body: "여행 #여행", pinned: true)]
    var json = try #require(JSONSerialization.jsonObject(with: Data(original.coreJSON().utf8)) as? [String: Any])
    json["smart"] = [["id": id.uuidString, "name": "여행", "query": "#여행", "conditions": ["고정됨"]]]
    let raw = String(decoding: try JSONSerialization.data(withJSONObject: json), as: UTF8.self)
    var db = try Library.fromCore(raw)
    #expect(db.folders.map(\.id) == [home, id])
    #expect(db.notes == original.notes)
    #expect(db.matches(.folder(id)).isEmpty)
    let draft = try db.newNote(in: id)
    db.notes.append(draft)
    #expect(db.matches(.folder(id)) == [draft])
    #expect(db.matches(.folder(home)) == original.notes)
    #expect(try Library.fromCore(db.coreJSON()) == db)
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".db")
    defer { try? FileManager.default.removeItem(at: url) }
    try db.write(url)
    #expect(try Library.read(url) == db)
  }
  @Test func tableEdit() throws {
    let body = "이전\n| 헤더 |  |\n| :--- | ---: |\n| A | B |\n\n이후"
    let block = try #require(Block.parse(body).first { $0.kind == .table })
    var t = MarkdownTable(block, separator: "| :--- | ---: |")
    #expect(t.cells[0] == ["헤더", ""])
    t.addRow(0)
    t.addColumn(0)
    t.cells[1][1] = "가|나 🌱"
    t.removeRow(2)
    t.removeColumn(0)
    let result = try #require(t.replacing(block, in: body))
    #expect(result.hasPrefix("이전\n|  |  |\n| --- | ---: |"))
    #expect(result.hasSuffix("\n\n이후"))
    let parsed = try #require(Block.parse(result).first { $0.kind == .table })
    #expect(MarkdownTable(parsed).cells == t.cells)
    #expect(t.replacing(block, in: "수정됨") == nil)
  }
  @Test @MainActor func sketch() throws {
    _ = NSApplication.shared
    let strokes = [
      Stroke(ink: .blue, width: 8, points: [.init(x: 5, y: 5), .init(x: 160, y: 160)]),
      Stroke(ink: .eraser, width: 24, points: [.init(x: 80, y: 80)]),
    ]
    let png = try Paper(strokes: strokes).png()
    let file = Attachment(name: "테스트.png", data: png, strokes: strokes)
    #expect(try JSONDecoder().decode(Attachment.self, from: JSONEncoder().encode(file)) == file)
    let bitmap = try #require(NSBitmapImageRep(data: png))
    #expect(bitmap.pixelsWide == 1280)
    #expect(bitmap.colorAt(x: 80, y: 80)!.redComponent < 0.5)
    #expect(bitmap.colorAt(x: 160, y: 160)!.redComponent > 0.95)
  }
  @MainActor func sample() throws -> Data {
    _ = NSApplication.shared
    let image = NSImage(size: NSSize(width: 680, height: 295), flipped: false) { rect in
      NSColor.white.setFill()
      rect.fill()
      ("INKBLOT 2026\n안녕하세요" as NSString).draw(
        at: NSPoint(x: 64, y: 64),
        withAttributes: [
          .font: NSFont.systemFont(ofSize: 66, weight: .medium), .foregroundColor: NSColor.black,
        ])
      return true
    }
    let tiff = try #require(image.tiffRepresentation)
    let rep = try #require(NSBitmapImageRep(data: tiff))
    return try #require(rep.representation(using: .png, properties: [:]))
  }
  @Test func vision() async throws {
    let png = try await sample()
    let result = try await OCR.read(png)
    print("Vision fixture:", result)
    #expect(result.contains("2026"))
    #expect(result.contains("안녕하세요"))
    var db = Library()
    let file = Attachment(name: "영수증.png", data: png, recognized: result)
    db.notes = [Note(folder: db.folders[0].id, body: "테스트", attachments: [file])]
    #expect(db.matches(.all, query: "안녕").count == 1)
    #expect(db.matches(.all, query: "영수증").count == 1)
  }
  @Test func invalidImage() async {
    await #expect(throws: Error.self) { try await OCR.read(Data([1, 2, 3])) }
  }
}

#if DEBUG
  import AVFoundation
  import CloudKit
  @Test func offlineEdits() throws {
    let n = Note(folder: UUID(), body: "합성 데이터")
    let record = try DraftSync.record(n)
    #expect(try DraftSync.decode(record) == n)
    var a = n
    a.body += " 변경"
    var b = n
    b.deleted = Date()
    #expect(DraftSync.resolve(base: n, local: a, remote: n) == .merged(a))
    #expect(DraftSync.resolve(base: n, local: n, remote: b) == .merged(b))
    #expect(DraftSync.resolve(base: n, local: a, remote: b) == .conflict(local: a, remote: b))
  }
  @Test func offlineAudio() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
    let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600))
    pcm.frameLength = 1600
    for i in 0..<1600 { pcm.floatChannelData![0][i] = Float(sin(Double(i) * 0.02)) * 0.1 }
    let file = try AudioDraft.encode(pcm)
    #expect(file.data.starts(with: Data("caff".utf8)))
    #expect(file.data.count > 6000)
  }
#endif

@Test func legacyLibrary() throws {
  let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".json")
  let id = UUID()
  let json = """
    {"version":1,"folders":[{"id":"\(id)","name":"예전 폴더"}],
    "smart":[{"id":"\(UUID())","name":"이전 필터","query":"예전"}],
    "notes":[{"id":"\(UUID())","folder":"\(id)","body":"예전 글","created":10,"updated":20,"pinned":true,
    "attachments":[{"id":"\(UUID())","name":"파일","data":"AQI="}]}]}
    """
  try Data(json.utf8).write(to: url)
  defer { try? FileManager.default.removeItem(at: url) }
  #expect(throws: Error.self) { try Library.read(url) }
  #expect(try Data(contentsOf: url) == Data(json.utf8))
}
