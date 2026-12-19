import AppKit

// Keep a sheet's text history independent of its parent note. IME updates are
// tentative until the delegate receives a change without marked text.
final class BlockTextView: SourceTextView {
  #if DEBUG
    var frameProbe: (() -> Void)?
  #endif
  private var syntax: String?
  private var painted: NSRange?
  func recolor(_ language: String) {
    syntax = language
    painted = nil
    updateColors()
  }
  private func updateColors() {
    guard let syntax, !hasMarkedText(), let storage = textStorage else { return }
    if painted != nil && storage.length <= 24000 { return }
    guard let area = SyntaxColor.viewport(self, length: storage.length) else { return }
    if let painted, NSIntersectionRange(area.visible, painted) == area.visible { return }
    painted = area.paint
    _ = SyntaxColor.paint(self, language: syntax, window: area.paint)
  }
  override func draw(_ rect: NSRect) {
    updateColors()
    #if DEBUG
      frameProbe?()
    #endif
    super.draw(rect)
  }
  private let history: UndoManager = {
    let m = UndoManager()
    m.groupsByEvent = false
    m.levelsOfUndo = 100
    return m
  }()
  func resetHistory() {
    history.removeAllActions()
    run = nil
    previousSelection = nil
    compositionStart = nil
  }
  private var nativeEdit = false
  override var undoManager: UndoManager? { isEditable && !nativeEdit ? history : nil }
  private enum Edit { case typing, backspace, forward, isolated }
  private final class Run {
    let kind: Edit
    var end: NSRange
    init(_ kind: Edit, _ end: NSRange) {
      self.kind = kind
      self.end = end
    }
  }
  private var run: Run?
  private var operation: Edit?
  private var previousSelection: NSRange?
  private var compositionStart: NSRange?

  // Unlike an open UndoManager group, this survives separate event loop turns
  // without combining unrelated document changes. The first edit owns the
  // snapshot; subsequent keystrokes only move its redo caret.
  private func performEdit(_ kind: Edit, _ perform: () -> Void) {
    let outer = operation
    if outer == nil {
      operation = kind
      previousSelection = compositionStart ?? selectedRange()
      if kind == .isolated { run = nil }
    }
    defer {
      operation = outer
      if outer == nil {
        if !hasMarkedText() { compositionStart = nil }
        previousSelection = nil
      }
    }
    perform()
  }

  func selectionChanged() {
    if operation == nil && !hasMarkedText() && selectedRange() != run?.end { run = nil }
  }
  override func resignFirstResponder() -> Bool {
    run = nil
    return super.resignFirstResponder()
  }
  override func setMarkedText(_ value: Any, selectedRange range: NSRange, replacementRange: NSRange)
  {
    if compositionStart == nil { compositionStart = self.selectedRange() }
    performEdit(.isolated) {
      super.setMarkedText(value, selectedRange: range, replacementRange: replacementRange)
    }
  }
  override func unmarkText() {
    if hasMarkedText() || compositionStart != nil {
      performEdit(.isolated) { super.unmarkText() }
    } else {
      super.unmarkText()
    }
  }
  override func insertText(_ value: Any, replacementRange: NSRange) {
    let input = (value as? NSAttributedString)?.string ?? (value as? String ?? "")
    let selection = selectedRange()
    let ordinary =
      !hasMarkedText() && compositionStart == nil && selection.length == 0
      && (replacementRange.location == NSNotFound || replacementRange == selection)
      && input.count == 1 && !input.contains(where: { $0.isNewline || $0 == "\t" })
    performEdit(ordinary ? .typing : .isolated) {
      super.insertText(value, replacementRange: replacementRange)
    }
  }
  override func deleteBackward(_ sender: Any?) {
    performEdit(selectedRange().length == 0 ? .backspace : .isolated) {
      super.deleteBackward(sender)
    }
  }
  override func deleteForward(_ sender: Any?) {
    performEdit(selectedRange().length == 0 ? .forward : .isolated) { super.deleteForward(sender) }
  }
  override func paste(_ sender: Any?) { performEdit(.isolated) { super.paste(sender) } }
  override func pasteAsPlainText(_ sender: Any?) {
    performEdit(.isolated) { super.pasteAsPlainText(sender) }
  }
  override func readSelection(from board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
    var result = false
    performEdit(.isolated) { result = super.readSelection(from: board, type: type) }
    return result
  }
  override func shouldChangeText(in range: NSRange, replacementString string: String?) -> Bool {
    if operation == nil { previousSelection = compositionStart ?? selectedRange() }
    nativeEdit = true
    defer { nativeEdit = false }
    return super.shouldChangeText(in: range, replacementString: string)
  }
  func remember(_ previous: String) {
    guard isEditable, !hasMarkedText(), !history.isUndoing, !history.isRedoing,
      previous.utf16.count != textStorage?.length || !previous.utf16.elementsEqual(string.utf16)
    else { return }
    let start =
      previousSelection
      ?? NSRange(location: min(previous.utf16.count, selectedRange().location), length: 0)
    let end = selectedRange()
    var kind = operation ?? .isolated
    if kind == .backspace || kind == .forward {
      let removed = previous.utf16.count - string.utf16.count
      let pos = kind == .backspace ? end.location : start.location
      if removed <= 0 || pos + removed > previous.utf16.count
        || (previous as NSString).substring(with: NSRange(location: pos, length: removed)).contains(
          where: { $0.isNewline })
      {
        kind = .isolated
      }
    }
    if let run, run.kind == kind, kind != .isolated, start == run.end, start.length == 0,
      end.length == 0
    {
      run.end = end
      return
    }
    let record = Run(kind, end)
    run = kind == .isolated ? nil : record
    history.levelsOfUndo = max(3, min(100, 16_000_000 / max(1, previous.utf8.count)))
    history.beginUndoGrouping()
    history.registerUndo(withTarget: self) { $0.restore(previous, start, inverse: record.end) }
    history.endUndoGrouping()
  }
  private func restore(_ text: String, _ selection: NSRange, inverse: NSRange) {
    run = nil
    previousSelection = nil
    compositionStart = nil
    let other = string
    history.registerUndo(withTarget: self) { $0.restore(other, inverse, inverse: selection) }
    string = text
    if NSMaxRange(selection) <= text.utf16.count { setSelectedRange(selection) }
    didChangeText()
    scrollRangeToVisible(selectedRange())
  }
  @objc func undo(_ sender: Any?) {
    if hasMarkedText() { unmarkText() }
    history.undo()
  }
  @objc func redo(_ sender: Any?) {
    if hasMarkedText() { unmarkText() }
    history.redo()
  }
  override func performKeyEquivalent(with e: NSEvent) -> Bool {
    if isEditable, window?.firstResponder === self,
      e.charactersIgnoringModifiers?.lowercased() == "z"
    {
      let flags = e.modifierFlags.intersection([.command, .shift, .option, .control])
      if flags == .command {
        undo(nil)
        return true
      }
      if flags == [.command, .shift] {
        redo(nil)
        return true
      }
    }
    return super.performKeyEquivalent(with: e)
  }
  override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
    if item.action == #selector(undo(_:)) { return history.canUndo }
    if item.action == #selector(redo(_:)) { return history.canRedo }
    return super.validateUserInterfaceItem(item)
  }
}
