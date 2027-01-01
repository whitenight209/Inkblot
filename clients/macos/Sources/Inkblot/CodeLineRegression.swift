#if DEBUG
  import AppKit

  extension Workspace {
    func codeLineRegression() async {
      guard isRegression else { exit(221) }
      var passed = true
      func check(_ ok: Bool, _ label: String) {
        NSLog("Code line %d %@", ok ? 1 : 0, label)
        if !ok { passed = false }
      }
      for tail in ["", "\n", "\n아래 문장", "\n\n아래 문장", "\n- [ ] 할 일"] {
        create(body: "위 문장\n" + tail)
        try? await Task.sleep(for: .milliseconds(220))
        guard let view = controller.view as? TreeTextView else { exit(222) }
        window.makeFirstResponder(view)
        let start = "위 문장\n".utf16.count
        func cursor(_ offset: Int, _ length: Int = 0) {
          view.setSelectedRange(NSRange(location: start + offset, length: length))
        }
        cursor(0)
        func type(_ text: String) { view.insertText(text, replacementRange: view.selectedRange()) }
        func enter() {
          let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36)!
          view.keyDown(with: event)
        }
        for letter in "/code" { type(String(letter)) }
        enter()
        try? await Task.sleep(for: .milliseconds(130))
        guard let initialHeader = view.headers.first else { exit(223) }
        initialHeader.choose?("swift")
        let empty = view.document
        type("x")
        view.deleteBackward(nil)
        view.deleteBackward(nil)
        view.deleteForward(nil)
        check(view.document == empty && view.selectedRange().location == start && initialHeader.source?() == "",
          "deleting the final character keeps the empty Swift block")
        view.layoutSubtreeIfNeeded()
        check(!initialHeader.isHidden && !initialHeader.deleteButton.isHidden &&
          initialHeader.language.frame.maxX <= initialHeader.copyButton.frame.minX &&
          initialHeader.copyButton.frame.maxX < initialHeader.deleteButton.frame.minX &&
          initialHeader.copyButton.frame.midY == initialHeader.deleteButton.frame.midY &&
          initialHeader.bounds.contains(initialHeader.deleteButton.frame), "language, copy, trash layout")
        view.setSelectedRange(NSRange(location: 0, length: 0))
        initialHeader.deleteButton.performClick(nil)
        let remaining = empty?.content?.filter { $0.type != "codeBlock" }
        check(view.headers.isEmpty && view.document?.content == remaining,
          "trash preserves surrounding paragraphs and checklist items")
        view.undo(nil)
        check(view.document == empty && view.headers.count == 1, "undo empty block deletion")
        guard let header = view.headers.first else { exit(226) }
        cursor(0)
        let after = String(view.string.dropFirst("위 문장\n".count))
        enter()
        check(header.source?() == "\n", "empty code")
        view.undo(nil)
        check(header.source?() == "", "undo empty code")
        type("{")
        enter()
        check(header.source?() == "{\n" && view.selectedRange().location == start + 2,
          "no extra indent after opening brace")
        view.undo(nil)
        type("}")
        cursor(1)
        enter()
        check(
          header.source?() == "{\n}" && view.selectedRange().location == start + 2,
          "one newline between braces")
        type("한글🌱")
        check(header.source?() == "{\n한글🌱}", "UTF-16 typing")
        view.undo(nil)
        view.undo(nil)
        check(header.source?() == "{}", "single undo for newline")
        view.redo(nil)
        check(header.source?() == "{\n}", "redo")
        cursor(0, 3)
        type("let a = 1")
        enter()
        check(
          header.source?() == "let a = 1\n",
          "Return stays in code, trailing length \(tail.utf16.count)")
        type("let b = 2")
        enter()
        enter()
        type("print(a + b)")
        let code = "let a = 1\nlet b = 2\n\nprint(a + b)"
        check(view.string == "위 문장\n" + code + after, "plain text")
        check(header.source?() == code, "multiline copy source")
        check(current?.body.contains("```swift\n" + code + "\n```") == true, "single block")
        cursor(0)
        enter()
        check(header.source?() == "\n" + code, "start of first line")
        view.deleteBackward(nil)
        check(header.source?() == code, "delete preceding newline")
        cursor(3)
        enter()
        check(header.source?()?.hasPrefix("let\n a") == true, "middle of line")
        view.undo(nil)
        cursor(code.utf16.count)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let paste = "\n// 한글 👩🏽‍💻\nlet z = 3\n"
        board.setString(paste, forType: .string)
        check(view.readSelection(from: board, type: .string), "paste")
        check(
          header.source?() == code + paste && view.string.hasSuffix(paste + after),
          "multiline paste with trailing newline")
        let event = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: .command,
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
          isARepeat: false, keyCode: 36)!
        check(view.performKeyEquivalent(with: event), "command Return")
        type("블록 밖")
        check(
          header.source?() == code + paste && current?.document.content?[2].type == "paragraph"
            && view.string.hasSuffix("블록 밖" + after), "exit to normal paragraph")
        check(current?.document.content?[1].attrs?.language == "swift", "language saved")
      }
      create(body: "```swift\nlet a = 1\n```\n문장\n```python\nx = 2\n```")
      try? await Task.sleep(for: .milliseconds(220))
      guard let editor = controller.view as? TreeTextView, editor.headers.count == 2 else { exit(227) }
      window.makeFirstResponder(editor)
      editor.setSelectedRange(NSRange(location: 0, length: 0))
      let before = editor.document
      func clickTrash(answer: String) {
        let timer = Timer(timeInterval: 0.2, repeats: false) { _ in
          MainActor.assumeIsolated {
            func find(_ view: NSView) -> NSButton? {
              if let button = view as? NSButton, button.title == answer { return button }
              return view.subviews.compactMap(find).first
            }
            guard let root = NSApp.modalWindow?.contentView, let button = find(root) else { exit(228) }
            button.performClick(nil)
          }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        editor.headers.last?.deleteButton.performClick(nil)
        timer.invalidate()
      }
      clickTrash(answer: "취소")
      check(editor.document == before, "cancel keeps both blocks")
      clickTrash(answer: "삭제")
      check(editor.headers.count == 1 && editor.string == "let a = 1\n문장", "confirm deletes second block only")
      editor.undo(nil)
      check(editor.document == before, "undo restores code and language")
      if let note = current { requestTransition(note) }
      try? await Task.sleep(for: .milliseconds(220))
      guard let published = controller.view as? TreeTextView, let readOnly = published.headers.first else { exit(229) }
      check(!published.isEditable && readOnly.deleteButton.isHidden && !readOnly.copyButton.isHidden,
        "published code only shows copy")
      create(body: "```swift\n" + String(repeating: "let value = 1\n", count: 1500) + "```\n아래")
      try? await Task.sleep(for: .milliseconds(220))
      guard let large = controller.view as? TreeTextView else { exit(225) }
      window.makeFirstResponder(large)
      large.setSelectedRange(NSRange(location: 0, length: 0))
      large.insertText("// ", replacementRange: large.selectedRange())
      for _ in 0..<40 {
        if large.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
          == .secondaryLabelColor
        {
          break
        }
        try? await Task.sleep(for: .milliseconds(50))
      }
      check(
        large.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
          == .secondaryLabelColor, "latest parse wins")
      check(
        large.selectedRange().location == 3 && large.string.hasSuffix("\n아래"),
        "async paint keeps selection")
      if !passed { exit(224) }
    }
  }
#endif
