import AppKit

@MainActor extension RichDocument {
  func display(_ size: CGFloat, expanded: Set<Int> = [], only line: Int? = nil)
    -> NSAttributedString
  {
    let value = NSMutableAttributedString(string: "")
    // Append adjacent unstyled paragraphs as one run, including their newlines.
    var plain = ""
    func flushPlain() {
      guard !plain.isEmpty else { return }
      let style = NSMutableParagraphStyle()
      style.lineSpacing = 4
      style.paragraphSpacing = 4
      value.append(
        NSAttributedString(
          string: plain,
          attributes: [
            .paragraphStyle: style, .foregroundColor: NSColor.labelColor,
            .font: NSFont.systemFont(ofSize: size, weight: .regular),
          ]))
      plain = ""
    }
    for i in line.map({ $0..<($0 + 1) }) ?? rows.indices {
      let row = rows[i]
      if row.plain {
        plain += row.source
        if i + 1 < rows.count { plain += "\n" }
        continue
      }
      flushPlain()
      let paragraph = NSMutableParagraphStyle()
      paragraph.lineSpacing = 4
      paragraph.paragraphSpacing = 4
      if row.table != nil {
        paragraph.tabStops = []
        paragraph.defaultTabInterval = 125
        paragraph.paragraphSpacing = 6
      }
      let heading = Heading.offset(row.prefix)
      let height = size + (heading ?? 0)
      let muted = row.prefix == "> " || row.checked
      var base: [NSAttributedString.Key: Any] = [
        .paragraphStyle: paragraph,
        .foregroundColor: muted ? NSColor.secondaryLabelColor : NSColor.labelColor,
        .font: NSFont.systemFont(ofSize: height, weight: heading == nil ? .regular : .bold),
      ]
      if row.literal || row.table != nil {
        base[.font] = NSFont.monospacedSystemFont(ofSize: size - 1, weight: .regular)
        base[.backgroundColor] = NSColor.quaternaryLabelColor.withAlphaComponent(0.075)
      }
      if let embed = row.embed {
        paragraph.minimumLineHeight = embed.displayHeight(expanded: expanded.contains(i)) + 12
        paragraph.maximumLineHeight = embed.displayHeight(expanded: expanded.contains(i)) + 12
        base[.foregroundColor] = NSColor.clear
        base[.backgroundColor] = NSColor.clear
      }
      if !row.label.isEmpty {
        var marker = base
        marker[.foregroundColor] = row.task ? NSColor.systemOrange : NSColor.secondaryLabelColor
        if row.task { marker[.font] = NSFont.systemFont(ofSize: size + 4) }
        value.append(NSAttributedString(string: row.label, attributes: marker))
      }
      let body = NSMutableAttributedString(string: row.content.string, attributes: base)
      row.content.enumerateAttribute(Inline.key, in: NSRange(location: 0, length: body.length)) {
        v, r, _ in
        let flags = v as? Int ?? 0
        func has(_ style: Style) -> Bool { flags & Inline.bit(style) != 0 }
        if has(.bold) || has(.code) {
          let weight: NSFont.Weight = has(.bold) || heading != nil ? .bold : .regular
          let font =
            has(.code)
            ? NSFont.monospacedSystemFont(ofSize: height, weight: weight)
            : NSFont.systemFont(ofSize: height, weight: weight)
          body.addAttribute(.font, value: font, range: r)
        }
        if has(.italic) { body.addAttribute(.obliqueness, value: 0.22, range: r) }
        if has(.underline) { body.addAttribute(.underlineStyle, value: 1, range: r) }
        if has(.strike) || row.checked {
          body.addAttribute(.strikethroughStyle, value: 1, range: r)
        }
        if has(.highlight) {
          body.addAttribute(
            .backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.36), range: r)
        }
      }
      value.append(body)
      if i + 1 < rows.count { value.append(NSAttributedString(string: "\n", attributes: base)) }
    }
    flushPlain()
    return value
  }
}

@MainActor final class RichView: NSTextView, NSTextViewDelegate {
  var document = RichDocument("")
  var changed: ((String) -> Void)?
  var openTable: ((Block) -> Void)?
  var unsupported: (() -> Void)?
  var pointSize: CGFloat = 15
  private final class TypingRun {
    var end: NSRange
    init(_ end: NSRange) { self.end = end }
  }
  private var run: TypingRun?
  private var typing = false
  private var pasting = false
  private let history = UndoManager()
  private var nativeEdit = false
  override var undoManager: UndoManager? {
    nativeEdit || composing || painting || insertion ? nil : history
  }
  override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool
  {
    nativeEdit = true
    defer { nativeEdit = false }
    return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
  }
  var presentEmbed: ((EmbedRequest) -> Void)?
  var cards: [Int: CardView] = [:]
  var lastOutline: [OutlineEntry] = []
  private var expandedRows = Set<Int>()
  var cardSources: [Int: String] = [:]
  override func layout() {
    super.layout()
    placeCards()
  }
  var floating: NSView?
  var commandList: [EditorCommand] = []
  var highlighted = 0
  override func keyDown(with event: NSEvent) {
    if !hasMarkedText(), !commandList.isEmpty {
      switch event.keyCode {
      case 53:
        hideTools()
        return
      case 125, 126:
        highlighted =
          (highlighted + (event.keyCode == 125 ? 1 : commandList.count - 1)) % commandList.count
        drawCommands()
        return
      case 36, 76, 48:
        runCommand(highlighted)
        return
      default: break
      }
    }
    super.keyDown(with: event)
  }
  override func mouseUp(with event: NSEvent) {
    super.mouseUp(with: event)
    showSelectionTools()
  }
  private var painting = false
  private var startAsBody = false
  private var pending: Int?
  private var changeRange: NSRange?
  private var composing = false
  private var insertion = false
  private var previousSelection = NSRange(location: 0, length: 0)
  func configure() {
    isRichText = true
    importsGraphics = false
    allowsUndo = false
    history.levelsOfUndo = 100
    history.groupsByEvent = false
    // NSTextView records edits in visible coordinates. They become invalid after
    // projecting Markdown, so register only whole source/selection transactions.
    usesFindBar = true
    isAutomaticQuoteSubstitutionEnabled = false
    isAutomaticDashSubstitutionEnabled = false
    isAutomaticTextReplacementEnabled = false
    isAutomaticSpellingCorrectionEnabled = false
    isAutomaticLinkDetectionEnabled = false
    textContainerInset = NSSize(width: 21, height: 10)
    delegate = self
    setAccessibilityLabel("리치 텍스트 메모")
  }
  @objc func undo(_ sender: Any?) {
    if hasMarkedText() { unmarkText() }
    history.undo()
  }
  @objc func redo(_ sender: Any?) {
    if hasMarkedText() { unmarkText() }
    history.redo()
  }
  override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
    if item.action == #selector(undo(_:)) { return history.canUndo }
    if item.action == #selector(redo(_:)) { return history.canRedo }
    return super.validateUserInterfaceItem(item)
  }
  override func underline(_ sender: Any?) { apply(.underline) }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
    let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
    if modifiers == .command, let key = event.charactersIgnoringModifiers?.lowercased() {
      if let style = ["b": Style.bold, "i": .italic, "u": .underline][key] {
        apply(style)
        return true
      }
      if key == "z" {
        undo(nil)
        return true
      }
    }
    if modifiers == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
      redo(nil)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
  func active(_ style: Style) -> Bool {
    let selection = selectedRange()
    let row = document.rows[document.index(selection.location)]
    let offset = selection.location - row.bodyStart - (selection.length == 0 ? 1 : 0)
    let bits = pending ?? Inline.flags(row.content, offset)
    if Inline.bit(style) != 0 { return bits & Inline.bit(style) != 0 }
    if style == .number { return row.prefix.hasSuffix(". ") }
    if style == .task { return row.task }
    return row.prefix == style.markers.0
  }
  override func paste(_ sender: Any?) {
    if !pastePlain(.general) { pasteAsPlainText(sender) }
  }
  @discardableResult func pastePlain(_ board: NSPasteboard) -> Bool {
    guard let value = board.string(forType: .string) else { return false }
    return pasteString(value)
  }

  func pasteString(_ source: String) -> Bool {
    var value = source
    let range = selectedRange()
    let row = document.rows[document.index(range.location)]
    if row.source.isEmpty && !row.literal && range.length == 0
      && !value.contains(where: { $0.isWhitespace }),
      let url = Embed.web(value), let host = url.host
    {
      let video = ["mp4", "mov", "m4v", "m3u8"].contains(url.pathExtension.lowercased())
      let name = Embed.youtubeID(url) == nil ? host : "YouTube"
      value = Embed(kind: video ? .video : .link, title: name, address: value).source + "\n"
    }
    pasting = true
    defer { pasting = false }
    insertText(value, replacementRange: range)
    return true
  }
  private var opening: Task<Void, Never>?
  private var openingSource: String?
  private var openingSize: CGFloat = 15
  private var indicator: OpeningIndicator?
  var preparing: Bool { opening != nil }

  func cancelOpen() {
    opening?.cancel()
    opening = nil
    openingSource = nil
    indicator?.cancel()
    indicator = nil
  }

  // NoteDetail creates a separate editor for each note. Keep the view mounted
  // for focus, but never let a placeholder become an editable empty note.
  func open(_ source: String, size: CGFloat, controller: TextController) {
    openingSize = size
    if let openingSource, openingSource.utf8.elementsEqual(source.utf8) { return }
    cancelOpen()
    if source.isEmpty || document.source.utf8.elementsEqual(source.utf8) {
      isEditable = true
      load(source, size: size)
      return
    }
    if let cached = controller.cache.lookup(source) {
      isEditable = true
      load(source, size: size, prepared: cached)
      return
    }
    isEditable = false
    openingSource = source
    if let scroll = enclosingScrollView {
      let panel = OpeningIndicator(frame: scroll.bounds)
      scroll.addSubview(panel, positioned: .above, relativeTo: nil)
      panel.frame = scroll.bounds
      indicator = panel
    }
    opening = Task { [weak self, weak controller] in
      guard let result = await DocumentWork.run({ PreparedBody(source) }) else { return }
      let projection = result.document
      guard !Task.isCancelled, let self else { return }
      let panel = self.indicator
      let finish = { [weak self, weak controller, weak panel] in
        guard let self, controller?.view === self, self.indicator === panel,
          self.openingSource?.utf8.elementsEqual(source.utf8) == true
        else { return }
        self.opening = nil
        self.openingSource = nil
        self.load(source, size: self.openingSize, prepared: projection)
        self.isEditable = true
        self.indicator?.cancel()
        self.indicator = nil
      }
      if let panel { panel.afterDisplay(finish) } else { finish() }
    }
  }

  func load(_ source: String, size: CGFloat, prepared: RichDocument? = nil) {
    guard !hasMarkedText(), !composing else { return }
    let different = !source.utf8.elementsEqual(document.source.utf8)
    if different {
      run = nil
      history.removeAllActions()
      pending = nil
    }
    if different || pointSize != size || textStorage?.length == 0 {
      pointSize = size
      document = prepared ?? RichDocument(source)
      render(selectedRange())
    }
  }
  private func render(_ selection: NSRange, only line: Int? = nil) {
    painting = true
    defer { painting = false }
    expandedRows = expandedRows.filter {
      document.rows.indices.contains($0) && document.rows[$0].source == cardSources[$0]
    }
    let sameText = string.utf8.elementsEqual(document.visible.utf8)
    let changedLine = sameText ? line : nil
    let offset = changedLine.map { document.rows[$0].start } ?? 0
    let display = document.display(pointSize, expanded: expandedRows, only: changedLine)
    let start = max(0, min(selection.location, document.length))
    let next = NSRange(location: start, length: min(selection.length, document.length - start))
    if sameText, let storage = textStorage {
      storage.beginEditing()
      display.enumerateAttributes(in: NSRange(location: 0, length: display.length)) { attrs, r, _ in
        storage.setAttributes(
          attrs, range: NSRange(location: r.location + offset, length: r.length))
      }
      storage.endEditing()
    } else {
      textStorage?.setAttributedString(display)
    }
    if selectedRange() != next { setSelectedRange(next) }
    previousSelection = next
    syncCards()
    updateTyping()
    changeRange = nil
  }
  private func updateTyping() {
    let pos = selectedRange().location
    let row = document.rows[document.index(pos)]
    let flags = pending ?? Inline.flags(row.content, pos - row.bodyStart - 1)
    var attrs: [NSAttributedString.Key: Any] = [
      .foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: pointSize),
    ]
    if let delta = Heading.offset(row.prefix) {
      attrs[.font] = NSFont.boldSystemFont(ofSize: pointSize + delta)
    } else if flags & Inline.bit(.bold) != 0 {
      attrs[.font] = NSFont.boldSystemFont(ofSize: pointSize)
    }
    if flags & Inline.bit(.italic) != 0 { attrs[.obliqueness] = 0.22 }
    if flags & Inline.bit(.underline) != 0 { attrs[.underlineStyle] = 1 }
    if flags & Inline.bit(.strike) != 0 { attrs[.strikethroughStyle] = 1 }
    if selectedRange().length == 0 { typingAttributes = attrs }
  }
  func textViewDidChangeSelection(_ notification: Notification) {
    guard !painting, !composing, !hasMarkedText(), changeRange == nil, !insertion else { return }
    if previousSelection != selectedRange() {
      run = nil
      pending = nil
      hideTools()
    }
    previousSelection = selectedRange()
  }
  func commit(
    _ source: String, _ selection: NSRange, prior: NSRange? = nil, projection: RichDocument? = nil,
    continuous: Bool = false, changedLine: Int? = nil
  ) {
    hideTools()
    let old = document.source
    let previous = prior ?? selectedRange()
    if !old.utf8.elementsEqual(source.utf8) {
      let recording = !history.isUndoing && !history.isRedoing
      if continuous, recording, let run, run.end == previous {
        run.end = selection
      } else {
        let step = TypingRun(selection)
        run = continuous && recording ? step : nil
        let ownGroup = recording && history.groupingLevel == 0
        if ownGroup { history.beginUndoGrouping() }
        history.registerUndo(withTarget: self) { view in
          view.pending = nil
          view.commit(old, previous, prior: step.end)
        }
        if ownGroup { history.endUndoGrouping() }
      }
      document = projection ?? RichDocument(source)
      changed?(source)
    }
    render(selection, only: changedLine)
    scrollRangeToVisible(selectedRange())
  }
  func textView(_ textView: NSTextView, shouldChangeTextIn r: NSRange, replacementString: String?)
    -> Bool
  {
    if preparing { return false }
    if painting || composing || hasMarkedText() { return true }
    let first = document.index(r.location)
    let last = document.index(NSMaxRange(r))
    if document.rows[first...last].contains(where: { $0.table != nil }) {
      let appendLine =
        first == last && r.length == 0 && replacementString == "\n"
        && r.location == document.rows[first].end
      if !appendLine {
        unsupported?()
        return false
      }
    }
    changeRange = r
    return true
  }
  override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
    hideTools()
    run = nil
    if !composing {
      let range = replacementRange.location == NSNotFound ? self.selectedRange() : replacementRange
      guard textView(self, shouldChangeTextIn: range, replacementString: "") else { return }
      composing = true
    }
    super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
  }
  override func unmarkText() {
    super.unmarkText()
    if composing && !insertion {
      composing = false
      syncInput()
    }
  }
  override func insertText(_ value: Any, replacementRange: NSRange) {
    guard !preparing else { return }
    typing =
      !pasting && !composing && !hasMarkedText() && selectedRange().length == 0
      && (replacementRange.location == NSNotFound || replacementRange == selectedRange())
    defer { typing = false }
    insertion = true
    let plain: Any = (value as? NSAttributedString)?.string ?? value
    super.insertText(plain, replacementRange: replacementRange)
    insertion = false
    if !hasMarkedText() {
      composing = false
      syncInput()
    }
  }
  override func resignFirstResponder() -> Bool {
    run = nil
    hideTools()
    if hasMarkedText() { unmarkText() }
    return super.resignFirstResponder()
  }
  func textDidChange(_ notification: Notification) {
    if !painting && !composing && !insertion && !hasMarkedText() { syncInput() }
  }
  private func syncInput() {
    guard !painting, !hasMarkedText() else { return }
    let visible = document.visible
    let old = visible as NSString
    let new = string as NSString
    if visible.utf8.elementsEqual(string.utf8) {
      changeRange = nil
      return
    }
    var range = changeRange ?? previousSelection
    let prior = previousSelection
    func fits(_ r: NSRange) -> Bool {
      guard NSMaxRange(r) <= old.length, new.length >= old.length - r.length else { return false }
      return old.substring(to: r.location).utf8.elementsEqual(new.substring(to: r.location).utf8)
        && old.substring(from: NSMaxRange(r)).utf8.elementsEqual(
          new.substring(from: new.length - old.length + NSMaxRange(r)).utf8)
    }
    if !fits(range) {
      var left = 0
      while left < min(old.length, new.length) && old.character(at: left) == new.character(at: left)
      { left += 1 }
      if left > 0 && CFStringIsSurrogateHighCharacter(old.character(at: left - 1)) { left -= 1 }
      var suffix = 0
      while suffix < min(old.length, new.length) - left
        && old.character(at: old.length - suffix - 1) == new.character(at: new.length - suffix - 1)
      { suffix += 1 }
      if suffix > 0 && CFStringIsSurrogateLowCharacter(old.character(at: old.length - suffix)) {
        suffix -= 1
      }
      range = NSRange(location: left, length: old.length - left - suffix)
    }
    let replacement = new.substring(
      with: NSRange(location: range.location, length: new.length - old.length + range.length))
    guard let (source, caret, line) = document.edit(range, replacement, typing: pending) else {
      render(prior)
      unsupported?()
      return
    }
    if replacement.contains("\n") { pending = nil }
    let needsTitle =
      document.source.isEmpty && !startAsBody && !replacement.isEmpty && !replacement.contains("\n")
      && source.first?.isLetter == true && RichRow(source).prefix.isEmpty
      && !RichRow(source).literal
    let raw = needsTitle ? "# " + source : source
    let index = document.index(range.location)
    let partial = line.flatMap {
      document.updatingLine(index, to: needsTitle ? raw : $0, source: raw)
    }
    let projected = partial ?? RichDocument(raw)
    // Keep the unchanged suffix to the right of the insertion point. Hidden delimiters
    // and replacement glyphs have different UTF-16 lengths from the text AppKit inserted.
    let mapped = max(0, projected.length - (document.length - NSMaxRange(range)))
    if mapped < caret, let last = replacement.last, "*~=`>".contains(last) { pending = 0 }
    // Projected Markdown delimiters (e.g. the space after ##) are their own step.
    let continuous =
      typing && prior == range && range.length == 0 && replacement.count == 1
      && !replacement.contains(where: { $0.isNewline || $0 == "\t" })
      && projected.visible.utf8.elementsEqual(string.utf8)
    commit(
      raw, NSRange(location: mapped, length: 0), prior: prior, projection: projected,
      continuous: continuous, changedLine: partial == nil ? nil : index)
    refreshCommands()
  }
  func apply(_ style: Style) {
    run = nil
    if hasMarkedText() { unmarkText() }
    let r = selectedRange()
    let i = document.index(r.location)
    let row = document.rows[i]
    if let item = row.embed {
      editBlock(i, item: item)
      return
    }
    if let table = row.table {
      openTable?(table)
      return
    }
    if style == .table {
      guard !row.literal else {
        unsupported?()
        return
      }
      let grid = "| 항목 | 내용 |\n| --- | --- |\n| A | B |"
      let values = row.source.isEmpty ? [grid, ""] : [row.source, grid, ""]
      let source = document.replacing(i...i, with: values)
      let next = RichDocument(source)
      let target = i + (row.source.isEmpty ? 0 : 1)
      guard next.rows.indices.contains(target), let block = next.rows[target].table else {
        unsupported?()
        return
      }
      commit(source, NSRange(location: next.rows[target].start, length: 0))
      openTable?(block)
      return
    }
    if style == .plain && i == 0 { startAsBody = true }
    if style == .link {
      insertBlock(.link)
      return
    }
    if Inline.bit(style) != 0 {
      guard !row.literal else {
        unsupported?()
        return
      }
      if r.length == 0 {
        pending =
          (pending ?? Inline.flags(row.content, r.location - row.bodyStart - 1)) ^ Inline.bit(style)
        updateTyping()
      } else if let source = document.inline(style, range: r) {
        commit(source, r)
      } else {
        unsupported?()
      }
    } else if let (source, selection) = document.block(style, range: r) {
      pending = nil
      commit(source, selection)
    } else {
      unsupported?()
    }
  }
  func activate(_ offset: Int) -> Bool {
    let i = document.index(offset)
    let row = document.rows[i]
    if let item = row.embed {
      editBlock(i, item: item)
      return true
    }
    if let table = row.table {
      openTable?(table)
      return true
    }
    guard row.task && offset < row.bodyStart else { return false }
    commit(
      document.replacing(i...i, with: [Markdown.toggled(row.source, index: 0)]), selectedRange())
    return true
  }
  override func mouseDown(with event: NSEvent) {
    hideTools()
    let point = convert(event.locationInWindow, from: nil)
    let offset = characterIndexForInsertion(at: point)
    if offset != NSNotFound, activate(offset) { return }
    super.mouseDown(with: event)
    showSelectionTools()
  }
  override func insertNewline(_ sender: Any?) {
    if !handleParagraphCommand(#selector(NSResponder.insertNewline(_:))) {
      super.insertNewline(sender)
    }
  }
  override func deleteBackward(_ sender: Any?) {
    if !handleParagraphCommand(#selector(NSResponder.deleteBackward(_:))) {
      super.deleteBackward(sender)
    }
  }
  private func handleParagraphCommand(_ command: Selector) -> Bool {
    guard !hasMarkedText(), !composing, selectedRange().length == 0 else { return false }
    let pos = selectedRange().location
    let i = document.index(pos)
    let row = document.rows[i]
    if command == #selector(NSResponder.deleteBackward(_:)), pos == row.bodyStart,
      !row.prefix.isEmpty
    {
      apply(.plain)
      return true
    }
    if command == #selector(NSResponder.insertNewline(_:)), row.table != nil, pos == row.end {
      commit(
        document.replacing(i...i, with: [row.source, ""]), NSRange(location: pos + 1, length: 0))
      return true
    }
    if command == #selector(NSResponder.insertNewline(_:)), pos == row.end,
      let prefix = Markdown.continuation(row.source), !row.literal
    {
      if prefix.isEmpty {
        apply(.plain)
      } else {
        let source = document.replacing(i...i, with: [row.source, prefix])
        let next = RichDocument(source)
        pending = nil
        commit(source, NSRange(location: next.rows[i + 1].end, length: 0))
      }
      return true
    }
    return false
  }
}

private final class EditorScroll: NSScrollView {
  override func layout() {
    super.layout()
    for case let panel as OpeningIndicator in subviews where panel.frame != bounds {
      panel.frame = bounds
    }
  }
}

@MainActor struct RichEditor {
  @ValueLink var text: String
  let controller: TextController
  let size: CGFloat
  let table: (Block) -> Void
  let unsupported: () -> Void
  func makeScroll() -> NSScrollView {
    let scroll = EditorScroll()
    scroll.hasVerticalScroller = true
    scroll.useSmallScrollers()
    scroll.autohidesScrollers = true
    let v = RichView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    v.isVerticallyResizable = true
    v.isHorizontallyResizable = false
    v.autoresizingMask = [.width]
    v.maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    v.textContainer?.containerSize = NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude)
    v.textContainer?.widthTracksTextView = true
    v.configure()
    controller.view = v
    scroll.documentView = v
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView) {
    let v = scroll.documentView as! RichView
    v.changed = { text = $0 }
    v.openTable = table
    v.presentEmbed = { [weak controller] request in controller?.embedRequest = request }
    v.unsupported = unsupported
    v.open(text, size: size, controller: controller)
  }
  static func dismantleNSView(_ scroll: NSScrollView, coordinator: ()) {
    guard let editor = scroll.documentView as? RichView else { return }
    editor.cancelOpen()
    editor.changed = nil
  }
}

extension RichView {
  func syncCards() {
    let indices = Set(document.rows.indices.filter { document.rows[$0].embed != nil })
    let outline =
      indices.contains { document.rows[$0].embed?.kind == .toc } ? OutlineEntry.live(document) : []
    let changedOutline = outline != lastOutline
    lastOutline = outline
    for i in Array(cards.keys)
    where !indices.contains(i) || (changedOutline && document.rows[i].embed?.kind == .toc)
      || cardSources[i] != document.rows[i].source
    {
      cards.removeValue(forKey: i)?.removeFromSuperview()
      cardSources.removeValue(forKey: i)
    }
    for i in indices where cards[i] == nil {
      guard let item = document.rows[i].embed else { continue }
      let host = CardView(
        rootView: EmbedCard(
          item: item, edit: { [weak self] in self?.editBlock(i, item: item) }, outline: outline,
          jump: { [weak self] line in
            guard let self, let target = document.rows.first(where: { $0.start == line }) else {
              return
            }
            let range = NSRange(location: target.bodyStart, length: 0)
            setSelectedRange(range)
            scrollRangeToVisible(range)
            window?.makeFirstResponder(self)
          },
          disclose: { [weak self] expanded in
            guard let self, document.rows.indices.contains(i), document.rows[i].embed == item else {
              return
            }
            if expanded { expandedRows.insert(i) } else { expandedRows.remove(i) }
            if !hasMarkedText() { render(selectedRange()) }
          }))
      cards[i] = host
      cardSources[i] = document.rows[i].source
      addSubview(host)
    }
    needsLayout = true
  }
  func placeCards() {
    guard !cards.isEmpty, !hasMarkedText(), let manager = layoutManager,
      let container = textContainer
    else { return }
    manager.ensureLayout(for: container)
    for (i, host) in cards {
      guard document.rows.indices.contains(i), let item = document.rows[i].embed,
        document.rows[i].start < string.utf16.count
      else { continue }
      let glyph = manager.glyphIndexForCharacter(at: document.rows[i].start)
      let rect = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
      let frame = NSRect(
        x: textContainerOrigin.x + 5, y: textContainerOrigin.y + rect.minY + 5,
        width: max(80, container.containerSize.width - 10),
        height: item.displayHeight(expanded: expandedRows.contains(i)))
      if host.frame != frame { host.frame = frame }
    }
  }
  func editBlock(_ index: Int, item: Embed) {
    guard document.rows.indices.contains(index), document.rows[index].embed == item else { return }
    let original = document.source
    presentEmbed?(
      EmbedRequest(item: item, existing: true) { [weak self] next in
        guard let self, document.source == original else { return }
        let pos = document.rows[index].start
        commit(
          document.replacing(index...index, with: next.map { [$0.source] } ?? []),
          NSRange(location: pos, length: 0))
      })
  }
  func insertBlock(_ kind: InsertKind, slash: Bool = false) {
    guard !preparing else { return }
    if hasMarkedText() { unmarkText() }
    let range = selectedRange()
    let i = document.index(range.location)
    let row = document.rows[i]
    guard !row.literal || row.embed != nil else {
      unsupported?()
      return
    }
    let original = document.source
    var draft = Embed(kind: kind, title: "", grid: kind == .grid ? ComplexGrid() : nil)
    if kind.extra { draft = .starter(kind) }
    if !kind.extra && range.length > 0 && NSMaxRange(range) <= row.end && row.table == nil {
      let selection = (string as NSString).substring(with: range)
      if Embed.web(selection) != nil { draft.address = selection } else { draft.title = selection }
    }
    let replace =
      slash || row.source.isEmpty
      || (range == NSRange(location: row.start, length: row.end - row.start) && kind == .link
        && row.table == nil && row.prefix.isEmpty && row.source == row.content.string)
    let plan = PagePlan(owner: self, original: original) { [weak self] value in
      guard let self, document.source.utf8.elementsEqual(original.utf8) else { return nil }
      let additions = replace ? [value.source, ""] : [row.source, value.source, ""]
      let source = document.replacing(i...i, with: additions)
      return source
    }
    let request = EmbedRequest(item: draft, existing: false, plan: plan) { [weak self] value in
      guard let self, let value, let source = plan.project(value) else { return }
      let result = RichDocument(source)
      let inserted = i + (replace ? 0 : 1)
      guard result.rows.indices.contains(inserted + 1), result.rows[inserted].embed != nil else {
        unsupported?()
        return
      }
      commit(
        source, NSRange(location: result.rows[inserted + 1].start, length: 0), prior: range,
        projection: result)
      DispatchQueue.main.async { [weak self] in if let self { window?.makeFirstResponder(self) } }
    }
    if kind == .toc || kind == .divider { request.save(draft) } else { presentEmbed?(request) }
  }
}
