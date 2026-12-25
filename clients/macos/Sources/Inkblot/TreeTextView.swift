import AppKit

@MainActor final class TreeTextView: NSTextView, NSTextViewDelegate {
  static let actions = [
    ("문단 추가", "insert"), ("체크리스트", "task"), ("코드 블록", "codeBlock"),
    ("표", "table"), ("행 추가", "addRow"), ("열 추가", "addColumn"),
    ("위로 이동", "up"), ("아래로 이동", "down"), ("블록 삭제", "deleteBlock")
  ]
  private weak var workspace: Workspace?
  private var noteID: UUID?
  private var engine: TreeEditor?
  private var document: DocumentNode?
  private var projection: TreeFrame?
  private var pointSize = 16.0
  private var applying = false

  func configure(_ w: Workspace, note: Note) {
    workspace = w
    noteID = note.id
    delegate = self
    isRichText = false
    allowsUndo = false
    isEditable = note.canEdit
    isAutomaticQuoteSubstitutionEnabled = false
    isAutomaticDashSubstitutionEnabled = false
    textContainerInset = NSSize(width: 42, height: 16)
  }

  func load(_ doc: DocumentNode, size: Double) {
    do {
      if document != doc {
        engine = try TreeEditor(document: doc.json)
        document = doc
        projection = try engine?.snapshot()
      } else if pointSize == size { return }
      pointSize = size
      if let projection { try apply(projection, save: false) }
    } catch { isEditable = false; NSApp.presentError(error) }
  }

  func textDidChange(_ notification: Notification) { commitInput() }
  override func unmarkText() {
    super.unmarkText()
    commitInput()
  }

  private func commitInput() {
    guard !applying, !hasMarkedText(), isEditable, let engine, string != projection?.text else { return }
    do {
      try apply(engine.input(text: string, caret: UInt32(NSMaxRange(selectedRange()))))
    } catch {
      if let projection { try? apply(projection, save: false) }
      NSSound.beep()
    }
  }

  func format(_ style: Style) {
    run(style == .plain ? "paragraph" : style == .dash ? "bullet" : String(describing: style))
  }

  @objc func undo(_ sender: Any?) { run("undo") }
  @objc func redo(_ sender: Any?) { run("redo") }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "z" {
      run(event.modifierFlags.contains(.shift) ? "redo" : "undo")
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  func run(_ action: String) {
    guard isEditable, let engine else { return }
    if hasMarkedText() { unmarkText() }
    let range = selectedRange()
    var value = ""
    if action == "link" {
      let alert = NSAlert()
      alert.messageText = "링크 주소"
      let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
      alert.accessoryView = field
      alert.addButton(withTitle: "적용")
      alert.addButton(withTitle: "취소")
      alert.window.initialFirstResponder = field
      guard alert.runModal() == .alertFirstButtonReturn else { return }
      value = field.stringValue
    }
    do {
      try apply(engine.command(action: action, start: UInt32(range.location),
                               end: UInt32(NSMaxRange(range)), value: value))
      scrollRangeToVisible(selectedRange())
    } catch { NSSound.beep() }
  }

  private func apply(_ frame: TreeFrame, save: Bool = true) throws {
    guard let storage = textStorage else { return }
    applying = true
    defer { applying = false }
    let doc = try DocumentNode.decode(frame.document)
    projection = frame
    if string != frame.text { string = frame.text }
    let base: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: pointSize), .foregroundColor: NSColor.textColor
    ]
    storage.beginEditing()
    storage.setAttributes(base, range: NSRange(location: 0, length: storage.length))
    let blocks = ["heading", "codeBlock", "table"]
    let ordered = frame.runs.filter { blocks.contains($0.style) }
      + frame.runs.filter { !blocks.contains($0.style) }
    for run in ordered {
      let range = NSRange(location: Int(run.start), length: Int(run.end - run.start))
      switch run.style {
      case "heading":
        let extra = run.value == "1" ? 10.0 : run.value == "2" ? 6.0 : 3.0
        storage.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: pointSize + extra), range: range)
      case "code", "codeBlock", "table":
        storage.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: pointSize, weight: .regular),
                               .backgroundColor: NSColor.quaternaryLabelColor], range: range)
      case "bold", "italic":
        storage.applyFontTraits(run.style == "bold" ? .boldFontMask : .italicFontMask, range: range)
      case "underline": storage.addAttribute(.underlineStyle, value: 1, range: range)
      case "strike": storage.addAttribute(.strikethroughStyle, value: 1, range: range)
      case "highlight": storage.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.4), range: range)
      case "link": storage.addAttribute(.link, value: run.value, range: range)
      default: break
      }
    }
    storage.endEditing()
    typingAttributes = base
    setSelectedRange(NSRange(location: min(Int(frame.caret), storage.length), length: 0))
    needsDisplay = true
    if save, doc != document, let noteID {
      document = doc
      workspace?.store.editContent(noteID) { $0.document = doc; $0.updated = Date() }
    }
  }

  private func markers(_ visit: (TreeRun, NSRect) -> Void) {
    guard let window, let projection else { return }
    for run in projection.runs where ["taskList", "bulletList", "orderedList", "blockquote", "horizontalRule"].contains(run.style) {
      let screen = firstRect(forCharacterRange: NSRange(location: Int(run.start), length: 0), actualRange: nil)
      var rect = convert(window.convertFromScreen(screen), from: nil)
      rect.origin.x = 10
      rect.size.width = 32
      visit(run, rect)
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    markers { run, rect in
      if dirtyRect.intersects(rect) {
        (run.value as NSString).draw(at: rect.origin, withAttributes: [
          .font: NSFont.systemFont(ofSize: pointSize), .foregroundColor: NSColor.controlAccentColor])
      }
    }
  }

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    var task: TreeRun?
    markers { run, rect in
      if run.style == "taskList", rect.contains(point) { task = run }
    }
    if let task, isEditable {
      setSelectedRange(NSRange(location: Int(task.start), length: 0))
      run("toggle")
    } else { super.mouseDown(with: event) }
  }
}
