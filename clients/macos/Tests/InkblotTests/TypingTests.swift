import AppKit
import Testing

@testable import Inkblot

@MainActor struct TypingTests {
  final class Model { var text = "" }
  private func session(_ initial: String = "", _ body: (BlockTextView, Model) -> Void) {
    _ = NSApplication.shared
    let model = Model()
    model.text = initial
    let coordinator = BlockInput.Coordinator(
      ValueLink(get: { model.text }, set: { model.text = $0 }))
    let view = BlockTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 250))
    view.isRichText = false
    view.allowsUndo = false
    view.string = initial
    view.setSelectedRange(NSRange(location: initial.utf16.count, length: 0))
    view.delegate = coordinator
    coordinator.view = view
    withExtendedLifetime(coordinator) { body(view, model) }
  }
  private func type(_ s: String, _ view: BlockTextView) {
    for ch in s { view.insertText(String(ch), replacementRange: view.selectedRange()) }
  }
  @Test func longTypingRun() {
    session("기준 ") { v, m in
      let s = String(repeating: "// test ", count: 18)
      type(s, v)
      #expect(m.text == "기준 " + s)
      v.undo(nil)
      #expect(m.text == "기준 " && v.selectedRange().location == 3)
      v.redo(nil)
      #expect(m.text == "기준 " + s && v.selectedRange().location == 3 + s.utf16.count)
    }
  }
  @Test func markedSelection() {
    session("이전 🌷 값") { v, m in
      let range = (m.text as NSString).range(of: "🌷")
      v.setSelectedRange(range)
      let unknown = NSRange(location: NSNotFound, length: 0)
      for input in ["ㅎ", "하", "한"] {
        v.setMarkedText(
          input, selectedRange: NSRange(location: 1, length: 0), replacementRange: unknown)
        #expect(m.text == "이전 🌷 값")
      }
      v.insertText("한", replacementRange: unknown)
      type("abc", v)
      v.undo(nil)
      #expect(m.text == "이전 한 값")
      v.undo(nil)
      #expect(m.text == "이전 🌷 값" && v.selectedRange() == range)
      v.redo(nil)
      v.redo(nil)
      #expect(m.text == "이전 한abc 값" && v.selectedRange().location == 7)
    }
  }
  @Test func deletionAndNewline() {
    session("앞줄\n") { v, m in
      type("a🙂", v)
      v.deleteBackward(nil)
      v.deleteBackward(nil)
      v.deleteBackward(nil)
      #expect(m.text == "앞줄")
      v.undo(nil)
      #expect(m.text == "앞줄\n")
      v.undo(nil)
      #expect(m.text == "앞줄\na🙂")
      v.undo(nil)
      #expect(m.text == "앞줄\n")
    }
  }
  @Test func replaceWholeSelectionAndBranch() {
    session("old") { v, m in
      v.selectAll(nil)
      v.insertText("new", replacementRange: v.selectedRange())
      type(" line", v)
      v.undo(nil)
      #expect(m.text == "new")
      v.undo(nil)
      #expect(m.text == "old" && v.selectedRange() == NSRange(location: 0, length: 3))
      type("x", v)
      #expect(!v.undoManager!.canRedo && m.text == "x")
    }
  }
}
