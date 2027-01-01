import AppKit
import Testing

@testable import Inkblot

@Suite(.serialized)
struct TableEditingTests {
  static let source =
    "위 문단\n\n| 이름 | 단계 | 상태 |\n| --- | --- | --- |\n| **한글** | B | 👨‍👩‍👧‍👦 |\n| e\u{301} | 끝 | 中 |\n\n아래 문단"
  static let actions = [
    "rowAbove", "rowBelow", "columnLeft", "columnRight", "deleteRow", "deleteColumn",
  ]

  @Test(arguments: actions, Array(0..<9))
  func change(_ action: String, _ index: Int) throws {
    let doc = DocumentNode.importing(Self.source)
    let engine = try TreeEditor(document: doc.json)
    let snapshot = try engine.snapshot()
    let cells = snapshot.runs.filter { $0.style == "cell" }
    try #require(cells.count == 9)
    let cell = cells[index]
    let frame = try engine.command(action: action, start: cell.end, end: cell.end, value: "")
    let edited = try DocumentNode.decode(frame.document)
    let table = try #require(edited.content?.first { $0.type == "table" })
    let rows = try #require(table.content)
    let old = try #require(doc.content?.first { $0.type == "table" }?.content)
    var expected = old.map { $0.content!.map { $0.content! } }
    let blank = [DocumentNode(type: "paragraph", content: [])]
    var r = index / 3
    var c = index % 3
    switch action {
    case "rowAbove", "rowBelow":
      if action == "rowBelow" { r += 1 }
      expected.insert(Array(repeating: blank, count: 3), at: r)
    case "columnLeft", "columnRight":
      if action == "columnRight" { c += 1 }
      for i in expected.indices { expected[i].insert(blank, at: c) }
    case "deleteRow":
      expected.remove(at: r)
      r = min(r, 1)
    default:
      for i in expected.indices { expected[i].remove(at: c) }
      c = min(c, 1)
    }
    #expect(rows.map { $0.content!.map { $0.content! } } == expected)
    for (i, row) in rows.enumerated() {
      #expect(row.content!.allSatisfy { $0.type == (i == 0 ? "tableHeader" : "tableCell") })
    }
    #expect(frame.text.hasPrefix("위 문단") && frame.text.hasSuffix("아래 문단"))
    let after = frame.runs.filter { $0.style == "cell" }
    #expect(frame.caret == after[r * expected[0].count + c].start)
    let undo = try engine.command(action: "undo", start: 0, end: 0, value: "")
    #expect(try DocumentNode.decode(undo.document) == doc)
    let redo = try engine.command(action: "redo", start: 0, end: 0, value: "")
    #expect(try DocumentNode.decode(redo.document) == edited)
    #expect(try TreeEditor(document: redo.document).snapshot().text == frame.text)
  }

  @Test func lastCell() throws {
    let engine = try TreeEditor(document: DocumentNode.importing("").json)
    _ = try engine.command(action: "component:table", start: 0, end: 0, value: "")
    _ = try engine.command(action: "deleteRow", start: 0, end: 0, value: "")
    let one = try engine.command(action: "deleteColumn", start: 0, end: 0, value: "")
    for op in ["deleteRow", "deleteColumn"] {
      #expect(throws: (any Error).self) {
        try engine.command(action: op, start: 0, end: 0, value: "")
      }
      #expect(try engine.snapshot().document == one.document)
    }
  }

  @MainActor @Test(arguments: [380, 520, 900], [13, 15, 19, 22])
  func boundaries(width: Int, size: Int) throws {
    _ = NSApplication.shared
    let tree = TreeTextView(frame: NSRect(x: 0, y: 0, width: width, height: 640))
    tree.textContainerInset = NSSize(width: 42, height: 16)
    tree.delegate = tree
    tree.load(.importing(Self.source), size: Double(size))
    tree.setSelectedRange(
      NSRange(location: (tree.string as NSString).range(of: "B").location, length: 0))
    tree.layoutSubtreeIfNeeded()
    let controls = tree.tableButtons
    try #require(controls.count == 8)
    for b in controls {
      #expect(tree.bounds.contains(b.frame))
      #expect(b.toolTip?.isEmpty == false)
      #expect(!b.isHidden)
    }
    let cell = tree.selectedRange().location
    #expect(tree.moveBetweenCells(backward: false))
    #expect(tree.selectedRange().location > cell)
    #expect(tree.moveBetweenCells(backward: true))
    #expect(tree.selectedRange().location == cell)
    tree.isEditable = false
    #expect(!tree.tableCommands(NSMenu()))
    #expect(!tree.moveBetweenCells(backward: false))
  }
}
