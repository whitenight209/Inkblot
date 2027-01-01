import AppKit
import Testing

@testable import Inkblot

@MainActor struct EditorExtensionTests {
  func plan(_ parent: Note) -> PagePlan {
    .init(original: parent.body) { parent.body + "\n" + $0.source + "\n" }
  }
  @Test func atomicPage() throws {
    let (store, a, b) = PublicationTests().fixture()
    let link = try store.linkNewPage(parent: a.id, title: b.title, plan: plan(a))
    let db = try Library.read(store.url)
    #expect(db.notes.count == 3)
    #expect(db.notes[0].attachments == a.attachments)
    #expect(db.notes[0].body == a.body + "\n" + link.source + "\n")
    #expect(link.address == db.notes[2].id.uuidString && link.address != b.id.uuidString)
    #expect(db.notes[2].folder == a.folder && db.notes[2].canEdit)
    #expect(throws: PageFailure.self) {
      try store.linkNewPage(parent: a.id, title: "stale", plan: plan(a))
    }
    #expect(store.db.notes == db.notes)
  }
  @Test func noPartialPage() throws {
    let (store, a, b) = PublicationTests().fixture()
    try FileManager.default.createDirectory(at: store.url, withIntermediateDirectories: true)
    #expect(throws: Error.self) { try store.linkNewPage(parent: a.id, title: "no", plan: plan(a)) }
    #expect(store.db.notes == [a, b])
    #expect(throws: PageFailure.self) {
      try store.linkNewPage(parent: a.id, title: " \n", plan: plan(a))
    }
    store.db.notes[0].publication = .published
    #expect(throws: PageFailure.self) {
      try store.linkNewPage(parent: a.id, title: "blocked", plan: plan(a))
    }
    #expect(store.db.notes.count == 2 && store.db.notes[0].body == a.body)
  }
  @Test func syntax() throws {
    // Exercise each grammar with a valid snippet instead of reading a keyword
    // from the implementation under test.
    let examples = [
      "text": "plain text", "swift": "let x = 42", "python": "def main(): pass",
      "javascript": "const x = true;", "typescript": "let x: number = 3;",
      "java": "public class Test {}", "kotlin": "fun main() {}", "go": "package main",
      "rust": "fn main() {}", "c": "int f() { return 1; }", "cpp": "auto x = 3;",
      "csharp": "public class Test {}", "ruby": "def test; true; end",
      "php": "<?php echo 1; ?>", "sql": "SELECT 1", "bash": "echo hello",
      "html": "<div>hello</div>", "css": "a { color: red; }", "json": "{\"key\": 1}",
      "yaml": "key: value", "markdown": "# Title"
    ]
    #expect(Set(examples.keys) == Set(Embed.languages))
    for (lang, sample) in examples {
      #expect(SyntaxColor.tokens(sample, language: lang).isEmpty == (lang == "text"), "\(lang)")
    }
    let text = "// 한글 👩🏽‍💻\nlet x = 12\nprint(\"a\")"
    let runs = SyntaxColor.tokens(text, language: "swift")
    #expect(runs.map(\.kind) == [.comment, .keyword, .number, .identifier, .string])
    #expect(
      runs.map { (text as NSString).substring(with: $0.range) } == [
        "// 한글 👩🏽‍💻", "let", "12", "print", "\"a\"",
      ])
    #expect(SyntaxColor.tokens("SELECT a FROM T", language: "sql").count == 2)
  }
  @Test func boundedColor() {
    _ = NSApplication.shared
    let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 320))
    let source = String(repeating: "let abc = 123 // hello\n", count: 24000)
    editor.layoutManager?.allowsNonContiguousLayout = true
    editor.string = source
    let selection = NSRange(location: 5, length: 2)
    editor.setSelectedRange(selection)
    let start = Date()
    let count = SyntaxColor.paint(editor, language: "swift")
    print("Color sample", source.utf16.count, count, Date().timeIntervalSince(start))
    let warm = Date()
    for _ in 0..<5 { _ = SyntaxColor.paint(editor, language: "swift") }
    print("Warm average seconds", Date().timeIntervalSince(warm) / 5)
    #expect(
      count > 0 && count < 4000 && editor.selectedRange() == selection && editor.string == source)
  }
  @Test func mathAndGraph() throws {
    _ = try FormulaParser.parse(#"\frac{\sqrt{x_2+\alpha}}{\frac{a}{b}} \leq \pi"#)
    for bad in [#"\unknown{z}"#, #"\frac{x}"#, "x^{", #"\begin{array}"#] {
      #expect(throws: Error.self) { try FormulaParser.parse(bad) }
      var item = Embed.starter(.math)
      item.detail = bad
      #expect(Embed.parse(item.source) == item)
    }
    let edges = try #require(FlowEdge.parse("flowchart LR\n시작 -->|예| 끝\n시작 -->|아니오| 시작"))
    #expect(edges.map(\.label) == ["예", "아니오"])
    #expect(FlowEdge.parse("flowchart LR\nA -->|bad") == nil)
    #expect(FlowEdge.parse("A → B → C")?.count == 2)
    #expect(FlowEdge.parse("sequenceDiagram\nA->>B: text") == nil)
  }
  @Test func portable() throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    var blocks = [Embed]()
    for kind in InsertKind.allCases where kind.extra {
      var b = Embed.starter(kind)
      if kind == .code { b.detail = "let text = 3\n```" }
      if [.file, .page, .image].contains(kind) {
        b.address = UUID().uuidString
        b.title = "name]"
        b.option = "../../file.png"
      }
      if [.image, .file].contains(kind) {
        try Data([0, 1]).write(to: folder.appending(path: b.address))
      }
      blocks.append(b)
    }
    var grid = ComplexGrid()
    grid.cells[1][0] = "a|b"
    _ = grid.merge(.init(row: 0, col: 0, down: 2, across: 2))
    blocks.append(.init(kind: .grid, title: "grid", grid: grid))
    let movie = UUID().uuidString + ".mov"
    try Data([3, 4]).write(to: folder.appending(path: movie))
    blocks.append(.init(kind: .video, title: "local", address: "inkblot-video:" + movie))
    let raw =
      "# Title\n- [x] task\n" + blocks.map(\.source).joined(separator: "\n") + "\n```\n---\n```\n"
    let note = Note(
      folder: UUID(), body: raw, attachments: [Attachment(name: "추가", data: Data([2]))],
      publication: .published)
    for flavor in PortableMarkdown.Flavor.allCases {
      let plan = PortableMarkdown(
        note: note, flavor: flavor, include: true, assets: folder, videos: folder)
      #expect(!plan.output.contains(":::inkblot") && !plan.output.contains("inkblot-video:"))
      #expect(plan.output.contains("````swift\nlet text = 3\n```\n````"))
      #expect(plan.output.contains(flavor == .common ? "- ☑ task" : "- [x] task"))
      #expect(plan.output.contains(flavor == .common ? "a|b" : "a\\|b"))
      #expect(plan.output.contains("```\n---\n```"))
      #expect(plan.resources.count == 4 && plan.losses.count >= 8)
      let dest = try plan.write(in: folder)
      for item in plan.resources {
        #expect(!item.path.contains(".."))
        #expect(FileManager.default.fileExists(atPath: dest.appending(path: item.path).path))
      }
      let reloaded = try String(contentsOf: dest.appending(path: "note.md"), encoding: .utf8)
      #expect(reloaded == plan.output)
      #expect(note.body == raw && note.status == .published)
    }
    let plain = PortableMarkdown(note: note, flavor: .gfm, include: false)
    #expect(plain.resources.isEmpty)
  }
}
extension EditorExtensionTests {
  @Test func parserInterop() throws {
    let link = Embed(kind: .link, title: "참고 자료", address: "https://example.org/a(b)")
    var code = Embed.starter(.code)
    code.detail = "func sample() {}"
    let note = Note(
      folder: UUID(), body: "# 제목\n\n" + link.source + "\n" + code.source + "\n- [ ] 확인")
    for flavor in PortableMarkdown.Flavor.allCases {
      let plan = PortableMarkdown(note: note, flavor: flavor, include: false)
      let parsed = try AttributedString(markdown: plan.output)
      #expect(String(parsed.characters).contains("func sample() {}"))
      #expect(parsed.runs.contains { $0.link?.host == "example.org" })
      let again = Block.parse(plan.output)
      #expect(
        again.contains { $0.kind == .code && $0.language == "swift" && $0.source == code.detail })
      #expect(again.contains { Embed.parse($0.source)?.kind == .link })
    }
  }
  @Test func exportFailureLeavesNoPartialBundle() throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let asset = Embed(kind: .file, title: "fixture", address: UUID().uuidString, option: "test.txt")
    let source = root.appending(path: asset.address)
    try Data([1]).write(to: source)
    let plan = PortableMarkdown(
      note: Note(folder: UUID(), body: asset.source), flavor: .gfm, include: true, assets: root)
    try FileManager.default.removeItem(at: source)
    #expect(throws: Error.self) { try plan.write(in: root) }
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
  }
}

extension EditorExtensionTests {
  @Test func distantDelimiter() {
    for (lang, open, close, kind) in [
      ("swift", "/*", "*/", SyntaxColor.Kind.comment), ("python", "'''", "'''", .string),
      ("swift", "\"\"\"", "\"\"\"", .string), ("typescript", "`", "`", .string),
      ("html", "<!--", "-->", .comment),
    ] {
      let source =
        open + "\n" + String(repeating: "한글🙂\n", count: 5000) + "let abc\n" + close + "\nlet tail"
      let area = (source as NSString).range(of: "let abc")
      let expected = SyntaxColor.Token(range: area, kind: kind)
      #expect(SyntaxColor.tokens(source, language: lang, range: area) == [expected])
    }
  }
  @Test func typingHistoryProjection() {
    let suite = LiveMarkdownTests()
    let view = suite.editor("## ")
    suite.type("Heading test", in: view)
    view.setSelectedRange(NSRange(location: 0, length: 2))
    view.undo(nil)
    #expect(view.document.source == "## ")
    view.redo(nil)
    #expect(view.document.source == "## Heading test")
    #expect(view.selectedRange() == NSRange(location: 12, length: 0))
    view.setSelectedRange(NSRange(location: 1, length: 0))
    view.setSelectedRange(NSRange(location: 12, length: 0))
    suite.type(" now", in: view)
    view.undo(nil)
    #expect(view.document.source == "## Heading test")
  }
}
