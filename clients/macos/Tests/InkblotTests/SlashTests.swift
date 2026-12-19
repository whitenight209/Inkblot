import SwiftUI
import Testing

@testable import Inkblot

@MainActor struct SlashTests {
  @Test func bilingual() {
    let aliases: [InsertKind: String] = [
      .grid: "복합", .link: "링크", .video: "영상", .youtube: "유튜브", .code: "코드", .callout: "안내",
      .toggle: "접기", .divider: "구분선", .image: "사진", .file: "첨부", .toc: "목차", .math: "수식",
      .diagram: "흐름도", .date: "날짜", .status: "상태", .decision: "결정", .page: "페이지",
    ]
    for kind in InsertKind.allCases {
      #expect(EditorCommand.matching(String(describing: kind).uppercased()).first?.kind == kind)
      #expect(EditorCommand.matching(aliases[kind]!).contains { $0.kind == kind })
    }
    #expect(EditorCommand.matching("복제").first?.action == "duplicate")
    #expect(EditorCommand.matching("변환").first?.action == "turn")
    #expect(EditorCommand.matching("turn 제목 4").first?.conversion == "#### ")
    #expect(EditorCommand.matching("unknown").isEmpty)
  }
  @Test func allOldMarkers() {
    let helper = LiveMarkdownTests()
    for command in EditorCommand.all where command.marker != nil {
      let v = helper.editor()
      helper.type("/" + String(command.search.split(separator: " ").first!), in: v)
      v.runCommand(0)
      if command.marker == "table" {
        #expect(v.document.rows.first?.table?.kind == .table)
      } else {
        #expect(v.document.source == command.marker)
      }
    }
  }
  @Test func records() throws {
    for kind in InsertKind.allCases where kind.extra {
      var value = Embed.starter(kind)
      if [.page, .file, .image].contains(kind) { value.address = UUID().uuidString }
      if [.callout, .toggle, .decision, .code].contains(kind) {
        value.detail = "```\n## 👋\n한글 | []\n\n"
      }
      let doc = RichDocument("## 앞\n" + value.source + "\n**뒤**")
      #expect(doc.rows.count == 3)
      #expect(doc.rows[1].embed == value)
      #expect(doc.replacing(2...2, with: ["뒤"]) == "## 앞\n" + value.source + "\n뒤")
      #expect(Block.parse(doc.source)[1].kind == .embed)
      #expect(RichDocument("~~~~\n" + value.source + "\n~~~~").rows.allSatisfy { $0.embed == nil })
    }
  }
  @Test func outline() {
    let raw = "# A\n```\n# hidden\n```\n## **B**\n###### C"
    #expect(OutlineEntry.entries(raw).map(\.id) == [0, 4, 5])
    #expect(OutlineEntry.live(RichDocument(raw)).map(\.title) == ["A", "B", "C"])
  }
  @Test func localFormats() {
    #expect(FlowEdge.parse("가 -> 나 -> 다\n가 -> 라")?.count == 3)
    #expect(FlowEdge.parse("a -> ") == nil)
    #expect(Formula.symbols(#"\sqrt{2}\pi"#) == "√(2)π")
    #expect(Embed.calendarDate("2024-02-29") != nil)
    #expect(Embed.calendarDate("2025-02-29") == nil)
    #expect(Embed.parse(":::inkblot-block {bad}") == nil)
  }
  @Test func assets() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "sample")
    try Data([0, 1, 2]).write(to: file)
    #expect(throws: (any Error).self) { try AssetLibrary.add(file, image: true, in: dir) }
    let id = try AssetLibrary.add(file, image: false, in: dir)
    let url = try #require(AssetLibrary.resolve(id, in: dir))
    #expect(try Data(contentsOf: url) == Data([0, 1, 2]))
    #expect(AssetLibrary.resolve("../sample", in: dir) == nil)
  }
  @Test func duplicateTable() {
    let helper = LiveMarkdownTests()
    let raw = "| a | b |\n| --- | --- |\n| 1 | 2 |"
    let v = helper.editor(raw + "\n")
    v.setSelectedRange(NSRange(location: v.document.length, length: 0))
    helper.type("/duplicate", in: v)
    v.runCommand(0)
    #expect(v.document.rows.compactMap(\.table).count == 2)
    #expect(v.document.source == raw + "\n\n" + raw + "\n")
  }
}
