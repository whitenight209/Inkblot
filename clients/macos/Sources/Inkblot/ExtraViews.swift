import AppKit
import UniformTypeIdentifiers

// Code, arrows and equations must retain straight quotes and literal punctuation.
@MainActor struct BlockInput {
  @ValueLink var text: String
  var language = "text"
  var readOnly = false
  func makeCoordinator() -> Coordinator { Coordinator($text) }
  func makeView(_ coordinator: Coordinator) -> NSScrollView {
    let scroll = BlockTextView.scrollableTextView()
    scroll.useSmallScrollers()
    let view = scroll.documentView as! NSTextView
    view.isRichText = false
    view.layoutManager?.allowsNonContiguousLayout = true
    view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
    view.allowsUndo = false
    view.isEditable = !readOnly
    view.isSelectable = true
    view.drawsBackground = false
    scroll.drawsBackground = false
    view.textColor = .labelColor
    view.setAccessibilityLabel(readOnly ? "코드 보기" : "블록 입력")
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.isAutomaticTextReplacementEnabled = false
    view.isAutomaticSpellingCorrectionEnabled = false
    view.textContainerInset = NSSize(width: 5, height: 6)
    view.string = text
    view.delegate = coordinator
    coordinator.view = view
    coordinator.language = language
    coordinator.refresh()
    return scroll
  }
  @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
    var text: ValueLink<String>
    weak var view: NSTextView?
    var language = ""
    func refresh() {
      (view as? BlockTextView)?.recolor(language)
    }
    init(_ value: ValueLink<String>) { text = value }
    func textViewDidChangeSelection(_ note: Notification) {
      (note.object as? BlockTextView)?.selectionChanged()
    }
    func textDidChange(_ note: Notification) {
      guard let view = note.object as? NSTextView, !view.hasMarkedText() else { return }
      (view as? BlockTextView)?.remember(text.wrappedValue)
      text.wrappedValue = view.string
      refresh()
    }
  }
}
extension Embed {
  @MainActor func copyCode(to board: NSPasteboard) -> Bool {
    guard kind == .code else { return false }
    board.clearContents()
    return board.setString(detail, forType: .string)
  }
}
