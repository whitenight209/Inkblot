#if DEBUG
  import AppKit
  extension Workspace {
    @MainActor func typingRegression(_ field: SourceTextView, finish: Bool = false) async {
      guard isRegression, let win = field.window, let sheet = win.contentView else { exit(121) }
      func pause(_ ms: Int = 75) async { try? await Task.sleep(for: .milliseconds(ms)) }
      func check(_ ok: Bool, _ label: String) {
        NSLog("Typing %d %@", ok ? 1 : 0, label)
        if !ok { exit(122) }
      }
      func send(
        _ target: NSTextView, _ s: String, _ key: UInt16, _ modifiers: NSEvent.ModifierFlags = []
      ) async {
        guard win.isKeyWindow && NSApp.isActive && win.firstResponder === target else {
          NSLog("Typing lost focus")
          exit(123)
        }
        for kind: NSEvent.EventType in [.keyDown, .keyUp] {
          let event = NSEvent.keyEvent(
            with: kind, location: .zero, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
            context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false,
            keyCode: key)!
          NSApp.sendEvent(event)
        }
        await pause(35)
      }
      func typeRun(_ target: NSTextView) async {
        for (ch, key) in zip("// test", [44, 44, 49, 17, 14, 1, 17]) {
          await send(target, String(ch), UInt16(key))
        }
      }
      func undo(_ target: NSTextView) async { await send(target, "z", 6, .command) }
      func redo(_ target: NSTextView) async { await send(target, "Z", 6, [.command, .shift]) }
      if finish {
        let base = field.string
        await send(field, "\r", 36)
        await typeRun(field)
        await undo(field)
        check(field.string == base + "\n", "Return boundary before typing")
        await undo(field)
        check(field.string == base, "Return separate undo")
        await redo(field)
        await redo(field)
        await pause(160)
        let range = NSRange(location: base.utf16.count + 1, length: 0)
        let color =
          field.layoutManager?.temporaryAttribute(
            .foregroundColor, atCharacterIndex: range.location, effectiveRange: nil) as? NSColor
        check(
          field.string == base + "\n// test"
            && field.selectedRange().location == field.string.utf16.count
            && color == .secondaryLabelColor, "saved typing redo and comment highlight")
        return
      }
      let control = NSTextView(frame: NSRect(x: 20, y: 20, width: 260, height: 52))
      control.isRichText = false
      control.allowsUndo = true
      sheet.addSubview(control)
      win.makeFirstResponder(control)
      await typeRun(control)
      check(control.string == "// test", "AppKit control input")
      await undo(control)
      NSLog("Native control after undo %@", String(reflecting: control.string))
      let reference = control.string
      win.makeFirstResponder(field)
      control.removeFromSuperview()
      let base = field.string
      field.setSelectedRange(NSRange(location: base.utf16.count, length: 0))
      await typeRun(field)
      check(field.string == base + "// test", "active sheet slash input")
      await undo(field)
      NSLog(
        "Block suffix after undo %@", String(reflecting: String(field.string.dropFirst(base.count)))
      )
      check(
        reference.isEmpty && field.string == base
          && field.selectedRange().location == base.utf16.count, "continuous typing undo parity")
      await redo(field)
      check(
        field.string == base + "// test"
          && field.selectedRange().location == field.string.utf16.count, "continuous typing redo")
      await undo(field)
      let start = base.utf16.count
      func at(_ pos: Int, _ length: Int = 0) -> NSRange {
        NSRange(location: start + pos, length: length)
      }
      await send(field, "t", 17)
      await send(field, "e", 14)
      field.setSelectedRange(at(1))
      field.setSelectedRange(at(2))
      await send(field, "s", 1)
      await send(field, "t", 17)
      await undo(field)
      check(
        field.string == base + "te" && field.selectedRange() == at(2),
        "cursor away and back splits run")
      await redo(field)
      field.setSelectedRange(at(1, 2))
      await send(field, "x", 7)
      check(field.string == base + "txt", "selection replacement")
      field.setSelectedRange(at(0))
      await undo(field)
      check(
        field.string == base + "test" && field.selectedRange() == at(1, 2),
        "restore replaced selection")
      await redo(field)
      check(
        field.string == base + "txt" && field.selectedRange() == at(2),
        "redo restores edit caret after move")
      await undo(field)
      field.setSelectedRange(at(4))
      await send(field, "\u{7f}", 51)
      await send(field, "\u{7f}", 51)
      await send(field, "s", 1)
      await undo(field)
      check(field.string == base + "te", "typing after deletion")
      await undo(field)
      check(field.string == base + "test" && field.selectedRange() == at(4), "backspace run")
      field.setSelectedRange(at(0))
      field.deleteForward(nil)
      field.deleteForward(nil)
      check(field.string == base + "st", "forward delete run")
      await undo(field)
      check(field.string == base + "test" && field.selectedRange() == at(0), "forward undo")
      field.setSelectedRange(at(4))
      let board = NSPasteboard.withUniqueName()
      defer { board.releaseGlobally() }
      board.setString("!", forType: .string)
      await send(field, "s", 1)
      check(field.readSelection(from: board, type: .string), "private pasteboard")
      await send(field, "t", 17)
      await undo(field)
      check(field.string == base + "tests!", "paste separates following typing")
      await undo(field)
      check(field.string == base + "tests", "one character paste undo")
      await undo(field)
      check(field.string == base + "test", "typing before paste")
      field.setSelectedRange(at(0, 4))
      field.deleteBackward(nil)
      await undo(field)
      check(
        field.string == base + "test" && field.selectedRange() == at(0, 4), "selection delete undo")
      await redo(field)
      check(field.string == base && field.selectedRange() == at(0), "selection delete redo")
      await send(field, "e", 14)
      await undo(field)
      await send(field, "t", 17)
      check(field.undoManager?.canRedo == false, "branch invalidates redo")
      await undo(field)
      check(field.string == base && field.selectedRange() == at(0), "back to original text")

    }
  }
#endif
