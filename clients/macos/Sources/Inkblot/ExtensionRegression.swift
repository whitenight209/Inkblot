#if DEBUG
  import SwiftUI

  @MainActor enum PageFixture {
    static var input: String?
    static var cancel = false
  }
  extension Workspace {
    @MainActor func extensionRegression(reopened: Bool) async {
      guard isRegression, let dir = Session.demo else { exit(116) }
      func wait(_ ms: Int = 500) async { try? await Task.sleep(for: .milliseconds(ms)) }
      func check(_ ok: Bool, _ name: String) {
        NSLog("Extension %d %@", ok ? 1 : 0, name)
        if !ok { exit(117) }
      }
      func find(_ root: NSView) -> SourceTextView? {
        if let text = root as? SourceTextView { return text }
        return root.subviews.compactMap { find($0) }.first
      }
      func colored(_ root: NSView, editable: Bool = false) -> Bool {
        guard let text = find(root), text.isEditable == editable, text.string.hasPrefix("let "),
          let manager = text.layoutManager
        else { return false }
        return manager.temporaryAttribute(
          .foregroundColor, atCharacterIndex: 0, effectiveRange: nil) != nil
      }
      scope = .all
      let prefix = "# 새 페이지 테스트\n"
      let child = "새 문서 🪴"
      var code = Embed.starter(.code)
      code.detail = "let value = 42 // 코드\nprint(\"한글\")"
      var math = Embed.starter(.math)
      math.detail = #"\frac{\sqrt{x^2+1}}{\frac{a}{b}}"#
      var diagram = Embed.starter(.diagram)
      diagram.detail = "flowchart LR\n시작 -->|검사| 완료"
      var head = prefix + code.source + "\n" + math.source + "\n" + diagram.source + "\n"
      if reopened {
        code.detail += "한🙂\n// test"
        head = prefix + code.source + "\n" + math.source + "\n" + diagram.source + "\n"
      }
      if !reopened {
        create(body: head)
      } else {
        selection = db.notes.first { $0.body.hasPrefix(prefix) }?.id
      }
      await wait()
      guard let id = selection, let v = controller.view as? RichView, let window = v.window,
        let root = window.contentView
      else { exit(118) }
      check(colored(root), "live code")
      if CommandLine.arguments.contains("--extension-only") {
        let rect = v.cards.values.reduce(CGRect.null) { $0.union($1.convert($1.bounds, to: root)) }
          .intersection(root.bounds)
        if let bmp = root.bitmapImageRepForCachingDisplay(in: rect) {
          root.cacheDisplay(in: rect, to: bmp)
          try? bmp.representation(using: .png, properties: [:])?.write(
            to: dir.appending(path: "cards.png"))
          NSLog("Cards in %@", dir.path)
        }
      }
      if !reopened {
        let count = db.notes.count
        window.makeFirstResponder(v)
        v.setSelectedRange(NSRange(location: v.document.length, length: 0))
        for ch in "/page" { v.insertText(String(ch), replacementRange: v.selectedRange()) }
        PageFixture.input = child
        PageFixture.cancel = true
        v.runCommand(0)
        await wait(1000)
        check(
          controller.embedRequest == nil && db.notes.count == count
            && current?.body == head + "/page", "cancel")
        PageFixture.input = child
        PageFixture.cancel = false
        v.refreshCommands()
        v.runCommand(0)
        await wait(1100)
        check(
          db.notes.count == count + 1 && controller.embedRequest == nil
            && v.document.rows.contains { $0.embed?.kind == .page }, "create")
        let after = v.document.source
        v.undo(nil)
        check(current?.body == head + "/page" && db.notes.count == count + 1, "undo link")
        v.redo(nil)
        check(current?.body == after, "redo link")
        let ix = v.document.rows.firstIndex { $0.embed?.kind == .code }!
        v.editBlock(ix, item: code)
        await wait()
        guard let sheet = window.attachedSheet?.contentView, let field = find(sheet) else {
          exit(119)
        }
        NSLog(
          "Initial code editable %d exact %d colored %d", field.isEditable ? 1 : 0,
          field.string == code.detail ? 1 : 0, colored(sheet, editable: true) ? 1 : 0)
        check(field.string == code.detail && colored(sheet, editable: true), "code editor")
        _ = NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        field.window?.makeKeyAndOrderFront(nil)
        await wait(300)
        field.window?.makeFirstResponder(field)
        let block = field as! BlockTextView
        var frames = 0
        var missing = 0
        var marked = 0
        block.frameProbe = { [weak block] in
          guard let block, block.string.hasPrefix("let ") else { return }
          frames += 1
          if block.hasMarkedText() { marked += 1 }
          if !colored(block, editable: true) {
            missing += 1
            NSLog("Missing color draw %d marked %d", frames, block.hasMarkedText() ? 1 : 0)
          }
        }
        await typingRegression(field)
        field.setSelectedRange(NSRange(location: field.string.utf16.count, length: 0))
        let un = NSRange(location: NSNotFound, length: 0)
        field.setMarkedText(
          "ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: un)
        check(
          field.hasMarkedText() && SyntaxColor.paint(field, language: "swift") == 0, "composition")
        field.needsDisplay = true
        field.window?.displayIfNeeded()
        await wait(100)
        check(marked > 0 && field.hasMarkedText(), "marked text painted")
        field.insertText("한", replacementRange: un)
        await wait(180)
        check(field.string == code.detail + "한" && colored(sheet, editable: true), "IME commit")
        func commandZ(redo: Bool) {
          let win = field.window!
          let flags: NSEvent.ModifierFlags = redo ? [.command, .shift] : [.command]
          let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
            context: nil, characters: redo ? "Z" : "z",
            charactersIgnoringModifiers: redo ? "Z" : "z", isARepeat: false, keyCode: 6)!
          NSLog(
            "⌘Z redo %d firstResponder %d group %d before %@", redo ? 1 : 0,
            win.firstResponder === field ? 1 : 0, field.undoManager?.groupingLevel ?? -1,
            String(reflecting: field.string))
          check(
            win.isKeyWindow && NSApp.isActive && win.firstResponder === field,
            "active shortcut target")
          NSApp.sendEvent(event)
        }
        field.insertText("🙂", replacementRange: field.selectedRange())
        await wait(150)
        commandZ(redo: false)
        await wait(150)
        NSLog("after ⌘Z %@", String(reflecting: field.string))
        check(
          field.string == code.detail + "한"
            && field.selectedRange().location == field.string.utf16.count, "code undo")
        commandZ(redo: true)
        await wait(150)
        NSLog("after ⇧⌘Z %@", String(reflecting: field.string))
        check(
          field.string == code.detail + "한🙂"
            && field.selectedRange().location == field.string.utf16.count, "code redo")
        await typingRegression(field, finish: true)
        block.frameProbe = nil
        NSLog("Color draws %d missing %d marked %d", frames, missing, marked)
        check(frames > 0 && missing == 0, "draw coverage")
        code.detail += "한🙂\n// test"
        head = prefix + code.source + "\n" + math.source + "\n" + diagram.source + "\n"
        NotificationCenter.default.post(name: Notification.Name("RegressionApply"), object: nil)
        await wait(900)
        check(
          v.document.source.hasPrefix(head) && controller.embedRequest == nil && !store.dirty,
          "apply and autosave after redo")
        perform(.portable)
        await wait()
        check(window.attachedSheet != nil && exporting?.id == id, "export sheet")
        exporting = nil
        await wait()
        for flavor in PortableMarkdown.Flavor.allCases {
          let plan = PortableMarkdown(note: current!, flavor: flavor, include: true)
          let path = try! plan.write(in: dir)
          let text = try! String(contentsOf: path.appending(path: "note.md"), encoding: .utf8)
          check(
            text.contains("```swift\n") && !text.contains(":::inkblot")
              && text.contains(math.detail) && text.contains(diagram.detail),
            "export " + flavor.rawValue)
        }
      }
      if reopened {
        let i = v.document.rows.firstIndex { $0.embed?.kind == .code }!
        v.editBlock(i, item: code)
        await wait()
        guard let sheet = window.attachedSheet?.contentView, let input = find(sheet) else {
          exit(119)
        }
        check(
          input.string == code.detail && colored(sheet, editable: true),
          "code sheet reopened with exact redo text")
        controller.embedRequest = nil
        await wait()
      }
      let notes = try! Library.read(store.url).notes
      let target = notes.first { $0.title == child }
      let link = v.document.rows.first { $0.embed?.kind == .page }?.embed
      check(
        target != nil && link?.address == target?.id.uuidString
          && notes.first { $0.id == id }?.body == v.document.source
          && v.document.source.hasPrefix(head), "atomic link + persisted source")
      mode = .preview
      await wait()
      check(colored(root), "preview")
      post(target!.id)
      await wait()
      check(current?.title == child, "navigation")
      let locked = "# 잠긴 코드\n" + code.source + "\n" + math.source + "\n" + diagram.source
      if !reopened {
        create(body: locked)
        try! store.transition(selection!, from: .draft)
      } else {
        selection = db.notes.first { $0.body == locked }?.id
      }
      await wait()
      insertEmbed(.page)
      check(
        colored(root) && !editable && current?.body == locked && controller.embedRequest == nil,
        "published colors and locked")
      let markers = EditorCommand.all.filter { $0.marker != nil && $0.marker != "table" }
      let intro = "# 문단 명령\n"
      let expected = intro + markers.map { $0.marker! + $0.title + " 🖋️\n" }.joined()
      if reopened {
        selection = db.notes.first { $0.body == expected }?.id
      } else {
        create(body: intro)
      }
      await wait()
      guard let paragraphs = controller.view as? RichView else { exit(120) }
      if !reopened {
        paragraphs.window?.makeFirstResponder(paragraphs)
        paragraphs.setSelectedRange(NSRange(location: paragraphs.document.length, length: 0))
        for command in markers {
          let query = "/" + String(command.search.split(separator: " ").first!)
          paragraphs.insertText(query, replacementRange: paragraphs.selectedRange())
          check(paragraphs.commandList.first?.marker == command.marker, "paragraph " + query)
          paragraphs.runCommand(0)
          paragraphs.insertText(
            command.title + " 🖋️\n", replacementRange: paragraphs.selectedRange())
        }
        await wait(700)
      }
      check(
        paragraphs.document.source == expected && current?.body == expected && !store.dirty,
        "paragraph Markdown persisted")
      print("Extension OK", reopened ? "new process" : "first process")
    }
  }
#endif
