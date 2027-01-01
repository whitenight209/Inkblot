import AppKit

@MainActor final class TreeTextView: NSTextView, NSTextViewDelegate {
  static let actions = [
    ("문단 추가", "insert"), ("체크리스트", "task"), ("코드 블록", "codeBlock"),
    ("표", "table"),
    ("위로 이동", "up"), ("아래로 이동", "down"), ("블록 삭제", "deleteBlock")
  ]
  private weak var workspace: Workspace?
  private var noteID: UUID?
  private var engine: TreeEditor?
  private(set) var document: DocumentNode?
  private var projection: TreeFrame?
  private var pointSize = 16.0
  private var applying = false
  private(set) var insertionMenu: InsertionMenu?
  private var hoverArea: NSTrackingArea?
  private var hoverPosition = 0
  private(set) lazy var plusButton: ClickButton = {
    let button = ClickButton("컴포넌트 삽입", icon: "plus.circle") { [weak self] in
      guard let self, canInsert(at: hoverPosition), blankLine(at: hoverPosition) else { return }
      window?.makeFirstResponder(self)
      setSelectedRange(NSRange(location: hoverPosition, length: 0))
      openMenu(.plus, from: hoverPosition)
    }
    button.isHidden = true
    button.isBordered = false
    button.contentTintColor = .secondaryLabelColor
    button.refusesFirstResponder = true
    return button
  }()
  private var trackingSelection = false
  private var blockRuns: [TreeRun] = []
  private var taskDepths = [Int: Int]()
  private let taskStep: CGFloat = 22
  private var colorTasks = [Task<Void, Never>]()
  private var tableColumns: [Int: Int] = [:]
  private var grids = [EditorGrid]()
  private var hoveredGrid: Int?
  private(set) var tableButtons = [ClickButton]()
  private var extraBottomInset: CGFloat = 0
  override var textContainerOrigin: NSPoint {
    let origin = super.textContainerOrigin
    return NSPoint(x: origin.x, y: origin.y - extraBottomInset)
  }
  private var styledWidth: CGFloat = 0
  private(set) var headers: [CodeHeader] = []
  private(set) var selectionBar: SelectionBar?
  private(set) var webLinks = [EditorLink]()
  private(set) var linkBar: LinkBar?
  private(set) var linkPlayer: LinkPlayer?
  private let previews = LinkPreviews()
  private var plainPaste = false

  func configure(_ w: Workspace, note: Note) {
    workspace = w
    noteID = note.id
    // Marker geometry uses NSLayoutManager. Choose the layout system before
    // loading content so the first marker never switches it during drawing.
    _ = layoutManager
    delegate = self
    previews.changed = { [weak self] url in self?.redrawLinks(for: url) }
    addSubview(plusButton)
    setAccessibilityLabel("메모 본문")
    isRichText = false
    allowsUndo = false
    isEditable = note.canEdit
    isAutomaticQuoteSubstitutionEnabled = false
    isAutomaticDashSubstitutionEnabled = false
    isAutomaticTextReplacementEnabled = false
    textContainerInset = NSSize(width: 42, height: 16)
  }

  func load(_ doc: DocumentNode, size: Double) {
    do {
      let opening = document == nil
      if document != doc {
        closeMenu()
        engine = try TreeEditor(document: doc.json)
        document = doc
        projection = try engine?.snapshot()
      } else if pointSize == size { return }
      pointSize = size
      if let projection { try apply(projection, save: false) }
      if opening {
        layoutManager?.ensureLayout(forCharacterRange: NSRange(location: 0, length: 0))
        scrollToBeginningOfDocument(nil)
      }
    } catch { isEditable = false; NSApp.presentError(error) }
  }

  private var pendingCodeEdit: (NSRange, String)?
  private func insideCode(_ range: NSRange) -> Bool {
    range.location != NSNotFound && blockRuns.contains {
      $0.style == "codeBlock" && Int($0.start) <= range.location && NSMaxRange(range) <= Int($0.end)
    }
  }

  private func task(at position: Int) -> TreeRun? {
    guard !taskDepths.isEmpty else { return nil }
    return projection?.runs.first { $0.style == "taskList" && $0.start <= position && position <= $0.end }
  }

  override func deleteBackward(_ sender: Any?) {
    let caret = selectedRange()
    if isEditable, !hasMarkedText(), caret.length == 0, let depth = taskDepths[caret.location] {
      run(depth > 0 ? "outdentTask" : "paragraph")
      return
    }
    super.deleteBackward(sender)
  }

  override func insertNewline(_ sender: Any?) {
    let caret = selectedRange()
    if isEditable, !hasMarkedText(), caret.length == 0, let row = task(at: caret.location), row.start == row.end {
      run("exitTask")
      return
    }
    guard isEditable, !hasMarkedText(), insideCode(selectedRange()) else {
      super.insertNewline(sender)
      return
    }
    run("codeNewline")
  }

  override func shouldChangeText(in range: NSRange, replacementString text: String?) -> Bool {
    pendingCodeEdit = nil
    // TextKit treats the separators around a code block as ordinary newlines.
    // Keep them intact when deleting from a caret, including in adjacent prose.
    if !applying, !hasMarkedText(), text == "", range.length > 0, selectedRange().length == 0,
      blockRuns.contains(where: { run in
        run.style == "codeBlock" &&
          ((range.location < run.start && NSMaxRange(range) >= run.start) ||
           (range.location <= run.end && NSMaxRange(range) > run.end))
      }) { return false }
    guard super.shouldChangeText(in: range, replacementString: text) else { return false }
    if !applying, !hasMarkedText(), let text, insideCode(range), projection?.text == string {
      pendingCodeEdit = (range, text)
    }
    return true
  }

  func textDidChange(_ notification: Notification) { commitInput() }
  override func unmarkText() {
    super.unmarkText()
    commitInput()
  }

  private func commitInput() {
    guard !applying, !hasMarkedText(), isEditable, let engine, string != projection?.text else { return }
    do {
      let previous = projection?.text ?? ""
      let caret = NSMaxRange(selectedRange())
      let edit = pendingCodeEdit
      pendingCodeEdit = nil
      // IME composition may combine multiple changes. Only use the proposed
      // replacement when it matches the text TextKit actually committed.
      if let (range, replacement) = edit, insideCode(range),
        NSMaxRange(range) <= previous.utf16.count,
        range.location + replacement.utf16.count == caret,
        (previous as NSString).replacingCharacters(in: range, with: replacement).utf16.elementsEqual(string.utf16) {
        try apply(engine.command(action: "codeReplace", start: UInt32(range.location),
                                 end: UInt32(NSMaxRange(range)), value: replacement))
      } else {
        try apply(engine.input(text: string, caret: UInt32(caret)))
      }
      updateMenuAfterInput(previous: previous, caret: caret)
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
    if event.modifierFlags.contains(.command), event.keyCode == 36, insideCode(selectedRange()) {
      run("insert")
      return true
    }
    if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "z" {
      run(event.modifierFlags.contains(.shift) ? "redo" : "undo")
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  func run(_ action: String) {
    guard isEditable, let engine else { return }
    if hasMarkedText() { unmarkText() }
    closeMenu()
    var range = selectedRange()
    if action == "deleteBlock", let code = blockRuns.first(where: {
      $0.style == "codeBlock" && $0.start <= range.location && range.location <= $0.end
    }) {
      deleteCodeBlock(code)
      return
    }
    // The core includes the block at the end offset. A trailing newline belongs
    // to the selected paragraph, not the next one.
    if ["title", "heading", "sub", "paragraph", "codeBlock"].contains(action), range.length > 0,
      (string as NSString).character(at: NSMaxRange(range) - 1) == 10 {
      range.length -= 1
    }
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
      let unwrap = action == "paragraph" && blockRuns.contains {
        $0.style == "codeBlock" && Int($0.start) <= range.location && Int($0.end) >= NSMaxRange(range)
      }
      var command = action == "codeBlock" || unwrap ? "toggleCodeBlock" : action
      if range.length == 0 && ["task", "table", "codeBlock", "bullet", "number", "quote", "title", "heading", "sub"].contains(action) {
        command = "component:" + action
      } else if action == "table" {
        let last = (string as NSString).rangeOfComposedCharacterSequence(at: NSMaxRange(range) - 1)
        range = NSRange(location: last.location, length: 0)
        command = "component:table"
      }
      try apply(engine.command(action: command, start: UInt32(range.location),
                               end: UInt32(NSMaxRange(range)), value: value))
      if action == "indentTask" || action == "outdentTask" { setSelectedRange(range) }
      revealCaret()
    } catch { NSSound.beep() }
  }

  private func revealCaret() {
    let pos = selectedRange().location
    if let container = textContainer { layoutManager?.ensureLayout(for: container) }
    let line = lineRect(pos)
    if let table = blockRuns.first(where: { $0.style == "table" && $0.start <= pos && pos <= $0.end }) {
      let bottom = lineRect(Int(table.end)).maxY + 40
      let top = lineRect(Int(table.start)).minY - 20
      if bottom - top <= visibleRect.height {
        scrollToVisible(NSRect(x: textContainerOrigin.x, y: max(0,top), width: 1, height: bottom - top))
        return
      }
    }
    scrollToVisible(NSRect(x: textContainerOrigin.x, y: max(0, line.minY - 12), width: 2, height: line.height + 24))
  }

  private func apply(_ frame: TreeFrame, save: Bool = true) throws {
    guard let storage = textStorage else { return }
    hideSelectionBar()
    hideLinkBar()
    plusButton.isHidden = true
    applying = true
    defer { applying = false }
    let doc = try DocumentNode.decode(frame.document)
    hoveredGrid = nil
    grids.removeAll()
    tableButtons.forEach { $0.isHidden = true }
    projection = frame
    let hadLinks = !webLinks.isEmpty
    webLinks = EditorLink.links(frame)
    let urls = Set(webLinks.filter { $0.display != .url }.map(\.url))
    previews.retainOnly(urls)
    for url in urls { previews.load(url) }
    let body = NSMutableParagraphStyle()
    body.paragraphSpacing = 5
    body.lineSpacing = 3
    func indented(_ depth: Int) -> NSParagraphStyle {
      let paragraph = body.mutableCopy() as! NSMutableParagraphStyle
      paragraph.headIndent = CGFloat(depth) * taskStep
      paragraph.firstLineHeadIndent = paragraph.headIndent
      return paragraph
    }
    let base: [NSAttributedString.Key: Any] = [
      .paragraphStyle: body,
      .font: NSFont.systemFont(ofSize: pointSize), .foregroundColor: NSColor.textColor
    ]
    storage.beginEditing()
    if string != frame.text {
      storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: frame.text)
    }
    storage.setAttributes(base, range: NSRange(location: 0, length: storage.length))
    colorTasks.forEach { $0.cancel() }
    colorTasks.removeAll()
    blockRuns = frame.runs.filter { $0.style == "codeBlock" || $0.style == "table" }
    // TextKit ignores paragraphSpacingBefore on the first line.
    // TextKit reserves symmetric insets. Leave the top margin unchanged when
    // creating room for column controls below a table at the end of a document.
    extraBottomInset = isEditable && doc.content?.last?.type == "table" ? 17 : 0
    let inset: CGFloat = (doc.content?.first?.type == "codeBlock" ? 54 : 16) + extraBottomInset
    if textContainerInset.height != inset { textContainerInset.height = inset }
    let tasks = (doc.content ?? []).filter { $0.type == "taskList" }
    let refreshTaskCursors = !taskDepths.isEmpty || !tasks.isEmpty
    taskDepths.removeAll(keepingCapacity: true)
    for (run, block) in zip(frame.runs.filter({ $0.style == "taskList" }), tasks) {
      taskDepths[Int(run.start)] = block.content?.first?.attrs?.depth ?? 0
    }
    let tables = (doc.content ?? []).filter { $0.type == "table" }
    tableColumns.removeAll()
    for (run, table) in zip(blockRuns.filter({ $0.style == "table" }), tables) {
      tableColumns[Int(run.start)] = table.content?.first?.content?.count ?? 1
    }
    let blocks = ["heading", "codeBlock", "table"]
    let ordered = frame.runs.filter { blocks.contains($0.style) }
      + frame.runs.filter { !blocks.contains($0.style) }
    for run in ordered {
      let range = NSRange(location: Int(run.start), length: Int(run.end - run.start))
      switch run.style {
      case "heading":
        let extra = run.value == "1" ? 10.0 : run.value == "2" ? 6.0 : 3.0
        storage.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: pointSize + extra), range: range)
      case "code":
        storage.addAttributes([
          .font: NSFont.monospacedSystemFont(ofSize: pointSize - 1, weight: .medium),
          .foregroundColor: NSColor.systemPink,
          .backgroundColor: NSColor.systemPink.withAlphaComponent(0.09)
        ], range: range)
      case "codeBlock":
        styleCode(run, range: range, storage: storage)
      case "table":
        styleTable(range, storage: storage)
      case "blockquote":
        storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: range)
      case "taskList":
        if let depth = taskDepths[range.location], depth > 0 {
          let full = NSRange(location: range.location, length: min(range.length + 1, storage.length - range.location))
          storage.addAttribute(.paragraphStyle, value: indented(depth), range: full)
        }
        if run.value == "☑" {
          storage.addAttributes([.foregroundColor: NSColor.secondaryLabelColor,
                                 .strikethroughStyle: 1], range: range)
        }
      case "bold", "italic":
        storage.applyFontTraits(run.style == "bold" ? .boldFontMask : .italicFontMask, range: range)
      case "underline": storage.addAttribute(.underlineStyle, value: 1, range: range)
      case "strike": storage.addAttribute(.strikethroughStyle, value: 1, range: range)
      case "highlight": storage.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.4), range: range)
      case "link": storage.addAttribute(.link, value: run.value, range: range)
      default: break
      }
    }
    for link in webLinks where link.display != .url { attach(link, to: storage) }
    storage.endEditing()
    styledWidth = bounds.width
    updateHeaders()
    needsLayout = true
    let caret = min(Int(frame.caret), storage.length)
    setSelectedRange(NSRange(location: caret, length: 0))
    var typing = base
    if let row = task(at: caret), let depth = taskDepths[Int(row.start)], depth > 0 {
      typing[.paragraphStyle] = indented(depth)
    }
    typingAttributes = typing
    needsDisplay = true
    if refreshTaskCursors || hadLinks || !webLinks.isEmpty { window?.invalidateCursorRects(for: self) }
    if save, doc != document {
      document = doc
      if let noteID { workspace?.store.editContent(noteID) { $0.document = doc; $0.updated = Date() } }
    }
  }

  private func markers(_ visit: (TreeRun, NSRect) -> Void) {
    guard let projection else { return }
    for run in projection.runs where ["taskList", "bulletList", "orderedList", "blockquote", "horizontalRule"].contains(run.style) {
      var rect = lineRect(Int(run.start))
      rect.origin.x = 10 + CGFloat(taskDepths[Int(run.start)] ?? 0) * taskStep
      rect.size.width = 32
      visit(run, rect)
    }
  }

  private func drawMarkers(_ dirtyRect: NSRect) {
    // Draw in the full background before NSTextView clips to its text inset.
    // Keep the graphics state used by symbols separate from the glyph pass.
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    markers { run, rect in
      if dirtyRect.intersects(rect) {
        if run.style == "taskList" {
          let checked = run.value == "☑"
          let symbol = NSImage(systemSymbolName: checked ? "checkmark.circle.fill" : "circle", accessibilityDescription: nil)
          let icon = NSRect(x: rect.minX + 10, y: rect.midY - 8, width: 16, height: 16)
          symbol?.withSymbolConfiguration(.init(hierarchicalColor: checked ? .controlAccentColor : .secondaryLabelColor))?
            .draw(in: icon, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
          return
        }
        if run.style == "blockquote" {
          NSColor.separatorColor.setFill()
          NSBezierPath(roundedRect: NSRect(x: 31, y: rect.minY, width: 3, height: rect.height), xRadius: 1.5, yRadius: 1.5).fill()
          return
        }
        (run.value as NSString).draw(at: rect.origin, withAttributes: [
          .font: NSFont.systemFont(ofSize: pointSize), .foregroundColor: NSColor.controlAccentColor])
      }
    }
  }

  private func taskTargets(_ visit: (TreeRun, NSRect) -> Void) {
    guard isEditable, !taskDepths.isEmpty, !hasMarkedText(), projection?.text == string else { return }
    let visible = visibleRect
    markers { run, rect in
      if run.style == "taskList", visible.intersects(rect) { visit(run, rect.intersection(visible)) }
    }
  }

  override func resetCursorRects() {
    super.resetCursorRects()
    taskTargets { _, rect in addCursorRect(rect, cursor: .pointingHand) }
    if !applying && !hasMarkedText() {
      for link in webLinks where link.display != .url {
        let rect = linkRect(link).intersection(visibleRect)
        if !rect.isEmpty { addCursorRect(rect, cursor: .pointingHand) }
      }
    }
  }

  func taskTarget(at point: NSPoint) -> TreeRun? {
    var target: TreeRun?
    taskTargets { run, rect in
      if rect.contains(point) { target = run }
    }
    return target
  }

  override func cursorUpdate(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    if taskTarget(at: point) != nil || webLink(at: point) != nil {
      NSCursor.pointingHand.set()
    } else {
      super.cursorUpdate(with: event)
    }
  }

  override func mouseDown(with event: NSEvent) {
    closeMenu()
    hideSelectionBar()
    let point = convert(event.locationInWindow, from: nil)
    hideLinkBar()
    if let task = taskTarget(at: point) {
      setSelectedRange(NSRange(location: Int(task.start), length: 0))
      run("toggle")
    } else if let link = webLink(at: point) {
      let rect = linkRect(link)
      if event.modifierFlags.contains(.command) || event.clickCount > 1 {
        NSWorkspace.shared.open(link.url)
      } else if link.youtube && link.display == .card && point.x <= rect.minX + min(146, rect.width * 0.32) {
        handleLink(.play, link)
      } else {
        window?.makeFirstResponder(self)
        setSelectedRange(NSRange(location: NSMaxRange(link.range), length: 0))
        showLinkBar(link)
      }
    } else {
      trackingSelection = true
      super.mouseDown(with: event)
      trackingSelection = false
      showSelectionBar()
    }
  }
}

extension TreeTextView {
  func textViewDidChangeSelection(_ notification: Notification) {
    guard !applying, !trackingSelection, !hasMarkedText() else { return }
    if let menu = insertionMenu, projection?.text == string,
      selectedRange() != NSRange(location: menu.end, length: 0) { closeMenu() }
    hideSelectionBar()
    hideLinkBar()
    showSelectionBar()
    updateTableButtons()
  }

  override func resignFirstResponder() -> Bool {
    closeMenu()
    hideSelectionBar()
    hideLinkBar()
    return super.resignFirstResponder()
  }

  override func cancelOperation(_ sender: Any?) {
    if insertionMenu != nil { closeMenu() }
    else if linkBar != nil { hideLinkBar() }
    else if selectionBar != nil { hideSelectionBar() }
    else { super.cancelOperation(sender) }
  }

  private func hideSelectionBar() {
    selectionBar?.removeFromSuperview()
    selectionBar = nil
  }

  private func showSelectionBar() {
    let range = selectedRange()
    guard isEditable, !hasMarkedText(), let window, window.firstResponder === self,
      range.length > 0, selectedRanges.count == 1, let projection, projection.text == string,
      !(string as NSString).substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return }

    let runs = projection.runs.filter { Int($0.start) < NSMaxRange(range) && Int($0.end) > range.location }
    let bar = SelectionBar(runs: runs, range: range) { [weak self] action in
      guard let self, selectedRange() == range else { return }
      run(action)
    }

    func line(at offset: Int) -> NSRect {
      let screen = firstRect(forCharacterRange: NSRange(location: offset, length: 0), actualRange: nil)
      return convert(window.convertFromScreen(screen), from: nil)
    }
    let first = line(at: range.location)
    let last = line(at: (string as NSString).rangeOfComposedCharacterSequence(at: NSMaxRange(range) - 1).location)
    let area = visibleRect.insetBy(dx: 4, dy: 4)
    let width = bar.frame.width, height = bar.frame.height
    let above = first.minY - height - 5
    let y = above >= area.minY ? above : last.maxY + 6
    bar.frame = NSRect(x: max(area.minX, min(first.minX, area.maxX - width)),
                       y: max(area.minY, min(y, area.maxY - height)), width: width, height: height)
    addSubview(bar)
    selectionBar = bar
  }
}

extension TreeTextView {
  private func styleCode(_ run: TreeRun, range: NSRange, storage: NSTextStorage) {
    let raw = storage.string as NSString
    if range.location == raw.length && range.location > 0 {
      let previous = range.location - 1
      let style = storage.attribute(.paragraphStyle, at: previous, effectiveRange: nil) as? NSParagraphStyle
      let space = (style?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
      space.paragraphSpacing += 44
      storage.addAttribute(.paragraphStyle, value: space, range: raw.lineRange(for: NSRange(location: previous, length: 0)))
    }
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineSpacing = 2
    paragraph.paragraphSpacing = 3
    let full = NSRange(location: range.location, length: min(range.length + 1, storage.length - range.location))
    storage.addAttributes([
      .font: NSFont.monospacedSystemFont(ofSize: pointSize - 1, weight: .regular),
      .paragraphStyle: paragraph, .foregroundColor: NSColor.labelColor
    ], range: full)
    let first = raw.lineRange(for: NSRange(location: range.location, length: 0))
    let top = paragraph.mutableCopy() as! NSMutableParagraphStyle
    top.paragraphSpacingBefore = 44
    storage.addAttribute(.paragraphStyle, value: top, range: first)
    let last = raw.lineRange(for: NSRange(location: NSMaxRange(range), length: 0))
    let bottom = (last == first ? top : paragraph).mutableCopy() as! NSMutableParagraphStyle
    bottom.paragraphSpacing = 15
    storage.addAttribute(.paragraphStyle, value: bottom, range: last)
    guard !run.value.isEmpty, range.length > 0 else { return }
    let source = raw.substring(with: range)
    let language = run.value
    func paint(_ tokens: [SyntaxColor.Token], on storage: NSTextStorage) {
      storage.beginEditing()
      defer { storage.endEditing() }
      for token in tokens {
        let offset = NSRange(location: token.range.location + range.location, length: token.range.length)
        storage.addAttribute(.foregroundColor, value: token.kind.color, range: offset)
      }
    }
    if range.length <= 16_384 {
      paint(SyntaxColor.tokens(source, language: language), on: storage)
    } else {
      // Keep large parses off the input thread and discard superseded results.
      colorTasks.append(Task { [weak self] in
        do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
        guard let tokens = await DocumentWork.run({ SyntaxColor.tokens(source, language: language) }),
          !Task.isCancelled, let self, !hasMarkedText(), let storage = textStorage,
          NSMaxRange(range) <= storage.length,
          (storage.string as NSString).substring(with: range).utf16.elementsEqual(source.utf16)
        else { return }
        paint(tokens, on: storage)
      })
    }
  }

  private func deleteCodeBlock(_ run: TreeRun) {
    guard let workspace, let engine, isEditable, !hasMarkedText(),
      workspace.current?.id == noteID, workspace.current?.canEdit == true,
      projection?.text == string, blockRuns.contains(run) else { return }
    let original = document
    if run.start != run.end,
      !workspace.confirm("코드 블록을 삭제할까요?", "블록 안의 코드도 함께 삭제됩니다.") { return }
    guard isEditable, !hasMarkedText(), self.engine === engine, document == original,
      workspace.current?.id == noteID, workspace.current?.canEdit == true else { return }
    closeMenu()
    window?.makeFirstResponder(self)
    do {
      try apply(engine.command(action: "deleteBlock", start: run.start, end: run.start, value: ""))
      revealCaret()
    } catch { NSSound.beep() }
  }

  private func updateHeaders() {
    let codes = blockRuns.filter { $0.style == "codeBlock" }
    while headers.count > codes.count { headers.removeLast().removeFromSuperview() }
    for (i, run) in codes.enumerated() {
      if headers.count == i {
        let header = CodeHeader(frame: .zero)
        headers.append(header)
        addSubview(header)
      }
      let header = headers[i]
      header.select(run.value)
      header.language.isEnabled = isEditable
      header.deleteButton.isHidden = !isEditable
      header.deleteButton.handler = { [weak self] in self?.deleteCodeBlock(run) }
      header.source = { [weak self] in
        guard let self, !hasMarkedText(), Int(run.end) <= (string as NSString).length else { return nil }
        return (string as NSString).substring(with: NSRange(location: Int(run.start), length: Int(run.end - run.start)))
      }
      header.choose = { [weak self] language in
        guard let self, isEditable, !hasMarkedText(), let engine else { return }
        do {
          let cursor = selectedRange()
          let next = try engine.command(action: "codeLanguage", start: run.start, end: run.start, value: language)
          try apply(next)
          setSelectedRange(cursor)
          window?.makeFirstResponder(self)
        } catch { NSSound.beep() }
      }
    }
  }

  private func styleTable(_ range: NSRange, storage: NSTextStorage) {
    let columns = max(1, tableColumns[range.location] ?? 1)
    let paragraph = NSMutableParagraphStyle()
    let step = max(1, (bounds.width - 2 * textContainerOrigin.x) / CGFloat(columns))
    paragraph.tabStops = (1..<columns).map { NSTextTab(textAlignment: .left, location: CGFloat($0) * step) }
    paragraph.defaultTabInterval = step
    paragraph.minimumLineHeight = pointSize + 10
    paragraph.paragraphSpacing = 7
    let full = NSRange(location: range.location, length: min(range.length + 1, storage.length - range.location))
    storage.addAttribute(.paragraphStyle, value: paragraph, range: full)
    let last = (storage.string as NSString).lineRange(for: NSRange(location: NSMaxRange(range), length: 0))
    let bottom = paragraph.mutableCopy() as! NSMutableParagraphStyle
    bottom.paragraphSpacing = isEditable ? 42 : 16
    storage.addAttribute(.paragraphStyle, value: bottom, range: last)
    let first = (storage.string as NSString).lineRange(for: NSRange(location: range.location, length: 0))
    let header = paragraph.mutableCopy() as! NSMutableParagraphStyle
    header.paragraphSpacingBefore = 6
    if first == last { header.paragraphSpacing = bottom.paragraphSpacing }
    storage.addAttributes([.paragraphStyle: header, .font: NSFont.systemFont(ofSize: pointSize, weight: .semibold)], range: first)
  }

  private func lineRect(_ position: Int) -> NSRect {
    guard let manager = layoutManager else { return .zero }
    manager.ensureLayout(forCharacterRange: NSRange(location: position, length: 0))
    let raw = string as NSString
    let offset = position == raw.length && position > 0 && raw.character(at: position - 1) != 10
      ? raw.rangeOfComposedCharacterSequence(at: position - 1).location : position
    let glyph = manager.glyphIndexForCharacter(at: offset)
    if glyph >= manager.numberOfGlyphs {
      return manager.extraLineFragmentRect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }
    let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
    let baseline = line.minY + manager.location(forGlyphAt: glyph).y
    let font = textStorage?.attribute(.font, at: offset, effectiveRange: nil) as? NSFont ?? NSFont.systemFont(ofSize: pointSize)
    return NSRect(x: textContainerOrigin.x, y: textContainerOrigin.y + baseline - font.ascender,
                  width: line.width, height: font.ascender - font.descender)
  }

  override func layout() {
    super.layout()
    guard !applying, !hasMarkedText(), !blockRuns.isEmpty || !webLinks.isEmpty, let storage = textStorage,
      projection?.text == string else { return }
    if styledWidth != bounds.width {
      styledWidth = bounds.width
      redrawLinks()
      for block in blockRuns where block.style == "table" {
        styleTable(NSRange(location: Int(block.start), length: Int(block.end - block.start)), storage: storage)
      }
    }
    if let linkBar { positionLinkBar(linkBar) }
    layoutTables()
    for (header, run) in zip(headers, blockRuns.filter({ $0.style == "codeBlock" })) {
      let top = lineRect(Int(run.start)).minY
      let x = textContainerOrigin.x - 9
      let frame = NSRect(x: x, y: top - 37, width: bounds.width - 2 * x, height: 30)
      header.isHidden = frame.minY < 0
      if header.frame != frame { header.frame = frame }
    }
  }

  override func drawBackground(in rect: NSRect) {
    super.drawBackground(in: rect)
    guard !applying, !hasMarkedText(), projection?.text == string else { return }
    drawMarkers(rect)
    guard !blockRuns.isEmpty else { return }
    let raw = string as NSString
    for run in blockRuns {
      let start = Int(run.start), end = Int(run.end)
      let code = run.style == "codeBlock"
      let first = lineRect(start), last = lineRect(end)
      let x = textContainerOrigin.x - 10
      let y = first.minY - (code ? 38 : 7)
      let box = NSRect(x: x, y: y, width: bounds.width - 2 * x, height: last.maxY - y + (code ? 9 : 7))
      guard box.intersects(rect) else { continue }
      let outline = NSBezierPath(roundedRect: box, xRadius: 10, yRadius: 10)
      NSGraphicsContext.saveGraphicsState()
      outline.addClip()
      NSColor.labelColor.withAlphaComponent(code ? 0.04 : 0.012).setFill()
      box.fill()
      let rules = NSBezierPath()
      func horizontal(_ y: CGFloat) {
        rules.move(to: NSPoint(x: box.minX, y: y))
        rules.line(to: NSPoint(x: box.maxX, y: y))
      }
      if code {
        horizontal(first.minY - 7)
      } else {
        var row = start
        while row <= end {
          let next = NSMaxRange(raw.lineRange(for: NSRange(location: row, length: 0)))
          let bottom = next > row && next <= end ? lineRect(next).minY - 7 : box.maxY
          if row == start {
            NSColor.labelColor.withAlphaComponent(0.055).setFill()
            NSRect(x: x, y: y, width: box.width, height: bottom - y).fill()
          }
          if bottom < box.maxY { horizontal(bottom) }
          if next <= row { break }
          row = next
        }
        let count = max(1, tableColumns[start] ?? 1)
        for i in 1..<count {
          let column = x + (box.width - 20) * CGFloat(i) / CGFloat(count)
          rules.move(to: NSPoint(x: column, y: y))
          rules.line(to: NSPoint(x: column, y: box.maxY))
        }
      }
      NSColor.separatorColor.setStroke()
      rules.lineWidth = 0.6
      rules.stroke()
      NSGraphicsContext.restoreGraphicsState()
      NSColor.separatorColor.setStroke()
      outline.lineWidth = 0.7
      outline.stroke()
    }
  }
}

extension TreeTextView {
  private func canInsert(at position: Int) -> Bool {
    guard isEditable, !hasMarkedText(), let projection, projection.text == string,
          position >= 0, position <= string.utf16.count else { return false }
    return !projection.runs.contains { run in
      switch run.style {
      case "codeBlock", "table", "horizontalRule":
        return Int(run.start) <= position && position <= Int(run.end)
      case "code", "link":
        return Int(run.start) < position && position <= Int(run.end)
      default: return false
      }
    }
  }

  private func blankLine(at position: Int) -> Bool {
    let raw = string as NSString
    guard position <= raw.length,
      let row = projection?.runs.first(where: {
        $0.style == "paragraph" && Int($0.start) <= position && Int($0.end) >= position
      }) else { return false }
    return raw.substring(with: NSRange(location: Int(row.start), length: Int(row.end - row.start)))
      .trimmingCharacters(in: .whitespaces).isEmpty
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let hoverArea { removeTrackingArea(hoverArea) }
    let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
                              owner: self, userInfo: nil)
    addTrackingArea(area)
    hoverArea = area
  }

  override func mouseExited(with event: NSEvent) {
    if event.trackingArea === hoverArea {
      plusButton.isHidden = true
      hoveredGrid = nil
      updateTableButtons()
    }
    super.mouseExited(with: event)
  }

  override func mouseMoved(with event: NSEvent) {
    super.mouseMoved(with: event)
    let point = convert(event.locationInWindow, from: nil)
    hoveredGrid = grids.firstIndex { $0.controls.contains(point) }
    updateTableButtons()
    if hoveredGrid == nil { updatePlus(at: point) } else { plusButton.isHidden = true }
  }

  func updatePlus(at point: NSPoint) {
    if !plusButton.isHidden && plusButton.frame.contains(point) { return }
    plusButton.isHidden = true
    guard insertionMenu == nil, selectionBar == nil, linkBar == nil, isEditable, !hasMarkedText() else { return }
    let pos = characterIndexForInsertion(at: point)
    guard pos != NSNotFound, canInsert(at: pos), blankLine(at: pos) else { return }
    let line = lineRect(pos)
    guard abs(line.midY - point.y) <= max(12, line.height / 2) else { return }
    hoverPosition = pos
    plusButton.frame = NSRect(x: 14, y: line.midY - 12, width: 24, height: 24)
    plusButton.isHidden = false
  }

  override func insertText(_ value: Any, replacementRange: NSRange) {
    // A second slash escapes the trigger already in the document.
    if let menu = insertionMenu, menu.mode == .slash, menu.end == menu.start + 1,
      ((value as? NSAttributedString)?.string ?? value as? String) == "/", !hasMarkedText(),
      selectedRange() == NSRange(location: menu.end, length: 0),
      replacementRange.location == NSNotFound || replacementRange == selectedRange() {
      closeMenu()
      return
    }
    super.insertText(value, replacementRange: replacementRange)
  }

  private func updateMenuAfterInput(previous: String, caret: Int) {
    let raw = string as NSString
    guard selectedRange().length == 0, caret <= raw.length else { closeMenu(); return }
    if let menu = insertionMenu {
      guard caret >= menu.queryStart, menu.end <= previous.utf16.count,
        (previous as NSString).substring(from: menu.end) == raw.substring(from: caret)
      else { closeMenu(); return }
      refreshMenu(at: caret)
      return
    }
    guard caret > 0, raw.length == previous.utf16.count + 1 else { return }
    let trigger = raw.character(at: caret - 1)
    guard trigger == 47 || trigger == 64 || trigger == 35, canInsert(at: caret - 1),
      caret == 1 || (Unicode.Scalar(raw.character(at: caret - 2)).map { CharacterSet.whitespacesAndNewlines.contains($0) } ?? false)
    else { return }
    openMenu(trigger == 47 ? .slash : trigger == 35 ? .tags : .notes, from: caret - 1)
  }

  private func openMenu(_ mode: InsertionMenu.Mode, from start: Int) {
    closeMenu()
    hideSelectionBar()
    plusButton.isHidden = true
    let menu = InsertionMenu(mode, start: start, end: selectedRange().location)
    if mode == .tags { menu.tagChoices = workspace?.tagSuggestions ?? [] }
    menu.pick = { [weak self] item in self?.choose(item) }
    insertionMenu = menu
    updateTableButtons()
    refreshMenu(at: selectedRange().location)
  }

  private func refreshMenu(at caret: Int) {
    guard let menu = insertionMenu, menu.queryStart <= caret else { return }
    let query = (string as NSString).substring(with: NSRange(location: menu.queryStart, length: caret - menu.queryStart))
    guard !query.contains(where: { $0.isNewline || $0 == "/" || $0 == "\t" }),
      !query.hasPrefix(" "), query.utf16.count <= 128 else { closeMenu(); return }
    let items: [InsertChoice]
    switch menu.mode {
    case .notes:
      items = workspace.map { InsertChoice.notes(query, in: $0.visibleLibrary, excluding: noteID) } ?? []
    case .tags:
      items = menu.tagChoices.filter {
        $0.lowercased().hasPrefix(query.lowercased())
      }.map { InsertChoice("tag", $0, "태그", "number") }
    default: items = InsertChoice.matching(query)
    }
    if menu.mode != .notes && items.isEmpty { closeMenu(); return }
    var anchor = lineRect(caret)
    if let window {
      revealCaret()
      let rect = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
      anchor = convert(window.convertFromScreen(rect), from: nil)
    }
    menu.update(items, end: caret, anchor: anchor, visible: window == nil ? bounds : visibleRect)
    if menu.superview == nil { addSubview(menu) }
  }

  private func closeMenu() {
    insertionMenu?.removeFromSuperview()
    insertionMenu = nil
  }

  func choose(_ item: InsertChoice) {
    guard let menu = insertionMenu, menu.items.contains(item), let engine,
      isEditable, !hasMarkedText(), selectedRange() == NSRange(location: menu.end, length: 0)
    else { closeMenu(); return }
    if item.action == "tag" {
      closeMenu()
      guard workspace?.tagSuggestions.contains(item.name) == true else { return }
      insertText("#" + item.name + " ", replacementRange: menu.range)
      return
    }
    if item.action == "mention" {
      menu.mode = .notes
      menu.queryStart = menu.end
      refreshMenu(at: menu.end)
      return
    }
    var value = ""
    if let id = item.target {
      guard let note = workspace?.visibleLibrary.notes.first(where: { $0.id == id && $0.deleted == nil }) else {
        closeMenu()
        return
      }
      value = id.uuidString + "\n" + note.title
    }
    closeMenu()
    do {
      try apply(engine.command(action: "component:" + item.action, start: UInt32(menu.start),
                               end: UInt32(menu.end), value: value))
      revealCaret()
    } catch { NSSound.beep() }
  }

  override func keyDown(with event: NSEvent) {
    if event.keyCode == 48, isEditable, !hasMarkedText(), insertionMenu == nil,
      event.modifierFlags.intersection([.command,.option,.control]).isEmpty {
      let backward = event.modifierFlags.contains(.shift)
      if task(at: selectedRange().location) != nil {
        run(backward ? "outdentTask" : "indentTask")
        return
      }
      if moveBetweenCells(backward: backward) { return }
    }
    if let menu = insertionMenu, !hasMarkedText(),
      event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
      switch event.keyCode {
      case 53: closeMenu(); return
      case 125, 126: menu.move(event.keyCode == 125 ? 1 : -1); return
      case 36, 76, 48:
        if let item = menu.current { choose(item); return }
        closeMenu()
      default: break
      }
    }
    super.keyDown(with: event)
  }

  func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
    let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:))
    if let url, let match = webLinks.first(where: { $0.url == url && NSLocationInRange(charIndex, $0.range) }) {
      showLinkBar(match)
      return true
    }
    guard let url, url.scheme == "inkblot", url.host == "note",
      let id = UUID(uuidString: url.lastPathComponent) else { return false }
    post(id)
    return true
  }
}

// These coordinates are shared by pointer hit testing, menus and row/column controls.
private struct EditorGrid {
  let cells: [TreeRun]
  let columns: Int
  let box: NSRect
  let rows: [NSRect]
  var controls: NSRect {
    NSRect(x: box.minX - 12, y: box.minY - 12, width: box.width + 41, height: box.height + 41)
  }
  var step: CGFloat { (box.width - 20) / CGFloat(columns) }
  func cell(at offset: Int) -> Int? {
    cells.firstIndex { Int($0.start) <= offset && offset <= Int($0.end) }
  }
  func cell(at point: NSPoint) -> Int? {
    guard box.contains(point), let row = rows.firstIndex(where: { $0.contains(point) }) else { return nil }
    let column = min(columns - 1, Int((point.x - box.minX) / max(1, step)))
    return row * columns + column
  }
}

extension TreeTextView {
  private func layoutTables() {
    guard let projection else { return }
    var remaining = projection.runs.filter { $0.style == "cell" }[...]
    grids = blockRuns.filter { $0.style == "table" }.compactMap { run in
      let cells = Array(remaining.prefix { $0.end <= run.end })
      remaining = remaining.dropFirst(cells.count)
      guard let columns = tableColumns[Int(run.start)], columns > 0, !cells.isEmpty,
        cells.count % columns == 0 else { return nil }
      let x = textContainerOrigin.x - 10
      let starts = stride(from: 0, to: cells.count, by: columns).map { lineRect(Int(cells[$0].start)).minY - 7 }
      let bottom = lineRect(Int(run.end)).maxY + 7
      let box = NSRect(x: x, y: starts[0], width: bounds.width - 2*x, height: bottom - starts[0])
      let rows = zip(starts, starts.dropFirst() + [bottom]).map { y, next in
        NSRect(x: x, y: y, width: box.width, height: next - y)
      }
      return EditorGrid(cells: cells, columns: columns, box: box, rows: rows)
    }
    updateTableButtons()
  }

  private var activeGrid: EditorGrid? {
    grids.first { $0.cell(at: selectedRange().location) != nil }
  }

  private func updateTableButtons() {
    let hovered = hoveredGrid.flatMap { grids.indices.contains($0) ? grids[$0] : nil }
    guard isEditable, !hasMarkedText(), insertionMenu == nil, selectionBar == nil,
      let grid = hovered ?? activeGrid else {
      for button in tableButtons { button.isHidden = true }
      return
    }
    let rowBoundaries = grid.rows.count + 1
    let needed = rowBoundaries + grid.columns + 1
    while tableButtons.count > needed { tableButtons.removeLast().removeFromSuperview() }
    while tableButtons.count < needed {
      let button = ClickButton("추가", icon: "plus.circle") {}
      button.bezelStyle = .accessoryBarAction
      button.showsBorderOnlyWhileMouseInside = true
      button.refusesFirstResponder = true
      button.image = button.image?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
      button.contentTintColor = .secondaryLabelColor
      addSubview(button)
      tableButtons.append(button)
    }
    for (i, button) in tableButtons.enumerated() {
      let row = i < rowBoundaries
      let index = row ? i : i - rowBoundaries
      let label = row
        ? (index == 0 ? "첫 행 위에 행 추가" : "\(index)행 아래에 행 추가")
        : (index == 0 ? "첫 열 왼쪽에 열 추가" : "\(index)열 오른쪽에 열 추가")
      button.toolTip = label
      button.setAccessibilityLabel(label)
      let width = row ? 20 : min(20, max(1, grid.step))
      // Extend the actual grid lines into the gutters, including both outside edges.
      let x = row ? grid.box.maxX + 19
        : (index == grid.columns ? grid.box.maxX : grid.box.minX + grid.step * CGFloat(index))
      let y = row ? (index == 0 ? grid.box.minY : grid.rows[index - 1].maxY) : grid.box.maxY + 19
      let frame = NSRect(x: x - width / 2, y: y - 10, width: width, height: 20)
      if button.frame != frame { button.frame = frame }
      button.isHidden = false
      button.handler = { [weak self] in
        guard let self else { return }
        let selected = grid.cell(at: selectedRange().location) ?? 0
        let previous = max(0, index - 1)
        let target = row ? previous * grid.columns + selected % grid.columns
          : selected / grid.columns * grid.columns + previous
        let action = row ? (index == 0 ? "rowAbove" : "rowBelow")
          : (index == 0 ? "columnLeft" : "columnRight")
        editCell(grid.cells[target], action)
      }
    }
  }

  private func editCell(_ cell: TreeRun, _ action: String) {
    guard isEditable, !hasMarkedText(), projection?.text == string else { return }
    window?.makeFirstResponder(self)
    setSelectedRange(NSRange(location: Int(cell.start), length: 0))
    run(action)
  }

  func moveBetweenCells(backward: Bool) -> Bool {
    guard isEditable, let grid = activeGrid, let index = grid.cell(at: selectedRange().location) else { return false }
    let next = index + (backward ? -1 : 1)
    if next == grid.cells.count {
      editCell(grid.cells[index - grid.columns + 1], "rowBelow")
    } else if next >= 0 {
      setSelectedRange(NSRange(location: Int(grid.cells[next].start), length: 0))
      revealCaret()
    }
    return true
  }

  @discardableResult
  func tableCommands(_ menu: NSMenu, at point: NSPoint? = nil) -> Bool {
    guard isEditable, !hasMarkedText(), let grid = point.map({ location in
      grids.first { $0.box.contains(location) }
    }) ?? activeGrid, let index = point.flatMap({ grid.cell(at: $0) }) ?? grid.cell(at: selectedRange().location)
    else { return false }
    let cell = grid.cells[index]
    func entry(_ name: String, _ action: String, _ icon: String, _ enabled: Bool = true) {
      let item = menu.command(name, enabled: enabled) { [weak self] in self?.editCell(cell, action) }
      item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
    }
    menu.autoenablesItems = false
    entry("위에 행 추가", "rowAbove", "arrow.up")
    entry("아래에 행 추가", "rowBelow", "arrow.down")
    menu.addItem(.separator())
    entry("왼쪽에 열 추가", "columnLeft", "arrow.left")
    entry("오른쪽에 열 추가", "columnRight", "arrow.right")
    menu.addItem(.separator())
    entry("행 삭제", "deleteRow", "minus.circle", grid.rows.count > 1)
    entry("열 삭제", "deleteColumn", "minus.circle", grid.columns > 1)
    return true
  }

  @discardableResult
  func taskCommands(_ menu: NSMenu, at position: Int? = nil) -> Bool {
    let selected = selectedRange()
    let target = position ?? selected.location
    guard isEditable, !hasMarkedText(), let row = task(at: target) else { return false }
    let range = NSLocationInRange(target, selected) || position == nil
      ? selected : NSRange(location: target, length: 0)
    let depth = taskDepths[Int(row.start)] ?? 0
    let previous = row.start == 0 ? nil : task(at: Int(row.start) - 1)
    let parent = previous.flatMap { taskDepths[Int($0.start)] }
    menu.autoenablesItems = false
    func add(_ title: String, _ action: String, _ symbol: String, _ enabled: Bool) {
      let item = menu.command(title, enabled: enabled) { [weak self] in
        guard let self else { return }
        window?.makeFirstResponder(self)
        setSelectedRange(range)
        run(action)
      }
      item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }
    add("할 일 들여쓰기", "indentTask", "increase.indent", (parent ?? -1) >= depth && depth < 8)
    add("할 일 내어쓰기", "outdentTask", "decrease.indent", depth > 0)
    return true
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    let menu = NSMenu()
    let point = convert(event.locationInWindow, from: nil)
    guard taskCommands(menu, at: characterIndexForInsertion(at: point)) || tableCommands(menu, at: point) else {
      return super.menu(for: event)
    }
    if let edit = super.menu(for: event) {
      menu.addItem(.separator())
      let submenu = NSMenuItem(title: "편집", action: nil, keyEquivalent: "")
      submenu.submenu = edit
      menu.addItem(submenu)
    }
    return menu
  }
}

extension TreeTextView {
  override func pasteAsPlainText(_ sender: Any?) {
    plainPaste = true
    defer { plainPaste = false }
    super.pasteAsPlainText(sender)
  }

  override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
    let range = selectedRange()
    if !plainPaste, isEditable, !hasMarkedText(), let projection, projection.text == string,
      let text = board.string(forType: .string) ?? board.string(forType: .URL),
      !text.contains(where: { $0.isWhitespace }), let url = Embed.web(text),
      !insideCode(range), !projection.runs.contains(where: {
        $0.style == "code" && $0.start <= range.location && NSMaxRange(range) <= $0.end
      }) {
      let card = projection.runs.contains {
        $0.style == "paragraph" && $0.start == range.location && $0.end == NSMaxRange(range)
          && range.length == 0
      }
      if changeLink("pasteLink", range, url, card ? .card : .inline) { return true }
    }
    return super.readSelection(from: board, type: type)
  }

  override func writeSelection(to board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
    let range = selectedRange()
    let links = webLinks.filter { $0.display != .url && NSIntersectionRange(range, $0.range).length > 0 }
    if type == .string, !links.isEmpty {
      let text = NSMutableString(string: (string as NSString).substring(with: range))
      for link in links.reversed() {
        text.replaceCharacters(in: NSRange(location: link.range.location - range.location, length: 1),
          with: link.url.absoluteString)
      }
      return board.setString(text as String, forType: .string)
    }
    return super.writeSelection(to: board, type: type)
  }

  private func attach(_ link: EditorLink, to storage: NSTextStorage) {
    let attachment = NSTextAttachment()
    let available = bounds.width - 2 * textContainerOrigin.x - 12
    let columns = blockRuns.first { $0.style == "table" && $0.start <= link.range.location && $0.end >= link.range.location }
      .flatMap { tableColumns[Int($0.start)] } ?? 1
    let width = max(40, floor(available / CGFloat(columns)) - (columns > 1 ? 8 : 0))
    let cell = LinkAttachment(link: link, metadata: previews.results[link.url], width: width, pointSize: pointSize)
    attachment.attachmentCell = cell
    storage.addAttributes([.attachment: attachment, .toolTip: link.url.absoluteString], range: link.range)
  }

  private func redrawLinks(for url: URL? = nil) {
    guard !applying, !hasMarkedText(), projection?.text == string, let storage = textStorage else { return }
    let links = webLinks.filter { $0.display != .url && (url == nil || $0.url == url) }
    guard !links.isEmpty else { return }
    storage.beginEditing()
    for link in links { attach(link, to: storage) }
    storage.endEditing()
    needsDisplay = true
    window?.invalidateCursorRects(for: self)
    if let linkBar { positionLinkBar(linkBar) }
  }

  func linkRect(_ link: EditorLink) -> NSRect {
    guard let manager = layoutManager, let container = textContainer,
      NSMaxRange(link.range) <= (string as NSString).length else { return .zero }
    let glyphs = manager.glyphRange(forCharacterRange: link.range, actualCharacterRange: nil)
    return manager.boundingRect(forGlyphRange: glyphs, in: container)
      .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
  }

  func webLink(at point: NSPoint) -> EditorLink? {
    guard !webLinks.isEmpty, !applying, !hasMarkedText(), let manager = layoutManager,
      let container = textContainer, projection?.text == string else { return nil }
    let relative = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
    let glyph = manager.glyphIndex(for: relative, in: container)
    guard glyph < manager.numberOfGlyphs else { return nil }
    let index = manager.characterIndexForGlyph(at: glyph)
    guard let link = webLinks.first(where: { NSLocationInRange(index, $0.range) }),
      linkRect(link).contains(point) else { return nil }
    return link
  }

  @discardableResult
  private func changeLink(_ command: String, _ range: NSRange, _ url: URL, _ mode: LinkDisplay) -> Bool {
    guard isEditable, !hasMarkedText(), let engine, projection?.text == string else { return false }
    var spec = ["href": url.absoluteString, "display": mode.rawValue]
    spec["title"] = previews.results[url]?.title
    do {
      let value = String(decoding: try JSONEncoder().encode(spec), as: UTF8.self)
      let frame = try engine.command(action: command, start: UInt32(range.location),
        end: UInt32(NSMaxRange(range)), value: value)
      closeMenu()
      try apply(frame)
      revealCaret()
      if command != "removeLink", let link = webLinks.first(where: { $0.range.location == range.location && $0.url == url }) {
        if mode != .url { previews.load(url, network: true) }
        showLinkBar(link)
      }
      return true
    } catch { return false }
  }

  private func hideLinkBar() {
    linkBar?.removeFromSuperview()
    linkBar = nil
  }
  private func positionLinkBar(_ bar: LinkBar) {
    let anchor = linkRect(bar.link)
    let area = visibleRect.insetBy(dx: 4, dy: 3)
    let above = anchor.minY - bar.frame.height - 4
    let y = above >= area.minY ? above : anchor.maxY + 4
    let x = max(area.minX, min(anchor.minX, area.maxX - bar.frame.width))
    bar.setFrameOrigin(NSPoint(x: x, y: min(area.maxY - bar.frame.height, y)))
  }

  private func showLinkBar(_ link: EditorLink) {
    hideLinkBar()
    hideSelectionBar()
    let bar = LinkBar(link, editable: isEditable) { [weak self] action in self?.handleLink(action, link) }
    linkBar = bar
    positionLinkBar(bar)
    addSubview(bar)
  }

  func handleLink(_ action: LinkBar.Action, _ link: EditorLink) {
    guard webLinks.contains(link), !hasMarkedText(), projection?.text == string else { return }
    switch action {
    case .display(let mode):
      guard mode != link.display, !link.table || mode != .card else { return }
      _ = changeLink("displayLink", link.range, link.url, mode)
    case .remove:
      _ = changeLink("removeLink", link.range, link.url, link.display)
    case .open:
      NSWorkspace.shared.open(link.url)
    case .copy:
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(link.url.absoluteString, forType: .string)
    case .refresh:
      previews.load(link.url, network: true, refresh: true)
    case .play:
      guard link.youtube, window != nil else { return }
      hideLinkBar()
      linkPlayer?.stop()
      linkPlayer = LinkPlayer(url: link.url, anchor: linkRect(link), editor: self)
      linkPlayer?.onClose = { [weak self] in self?.linkPlayer = nil }
    }
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    if newWindow == nil {
      linkPlayer?.stop()
      linkPlayer = nil
      hideLinkBar()
      previews.retainOnly([])
    }
    super.viewWillMove(toWindow: newWindow)
  }
}
