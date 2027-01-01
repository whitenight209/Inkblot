#if DEBUG
  import AppKit
  extension Workspace {
    var isRegression: Bool {
      guard let path = Session.demo, CommandLine.arguments.contains("--regression") else {
        return false
      }
      return FileManager.default.fileExists(atPath: path.appending(path: ".regression").path)
    }
    @MainActor func measureDialog(_ alert: NSAlert, _ field: NSTextField) {
      let timer = Timer(timeInterval: 0.45, repeats: false) { _ in
        MainActor.assumeIsolated {
          let focused =
            field.currentEditor() != nil && field.currentEditor() === alert.window.firstResponder
          let text = Self.testName
          if let button = alert.accessoryView?.subviews.compactMap({ $0 as? NSButton }).first(
            where: { $0.title == "고정됨" })
          {
            button.performClick(nil)
          }
          field.currentEditor()?.insertText(text)
          let width = field.visibleRect.intersection(field.bounds).width
          let expected = (text as NSString).size(withAttributes: [.font: field.font!]).width
          print(
            "Dialog field", field.frame, "visible", field.visibleRect, "needed", expected,
            "focused", focused, "text", field.stringValue)
          if !focused || width < expected + 15 || field.visibleRect.height < 20
            || field.stringValue != text
          {
            Self.failed = true
          }

          alert.buttons.first?.performClick(nil)
        }
      }
      RunLoop.main.add(timer, forMode: .modalPanel)
    }
    @MainActor static var testName = "테스트 폴더"
    @MainActor static var failed = false
    @MainActor func regression() async {
      guard isRegression else { return }
      func wait() async { try? await Task.sleep(for: .milliseconds(600)) }
      await wait()
      if CommandLine.arguments.contains("--ui-audit") {
        await auditUI()
        exit(0)
      }
      if CommandLine.arguments.contains("--shell-only") {
        if CommandLine.arguments.contains("--check-reload") {
          guard let dir = Session.demo,
            let expected = try? Library.read(dir.appending(path: ".before-restart.json")),
            db == expected else { exit(185) }
          if CommandLine.arguments.contains("--links-only") { await smartLinkRegression(reopened: true) }
          if CommandLine.arguments.contains("--todo-only") { checkTaskDisplay("todo-reopened") }
          if CommandLine.arguments.contains("--locks-only") {
            guard let folder = db.folders.first(where: { $0.name == "개인" }),
              closed(folder.id), locks.opened.isEmpty, locks.accepts("공용 test 🐳"),
              !results.contains(where: { $0.folder == folder.id || $0.title == "하위 문서" })
            else { exit(193) }
          }
          if CommandLine.arguments.contains("--insert-only") {
            selection = db.notes.first { $0.title == "컴포넌트 테스트" }?.id
            await wait()
            guard let editor = controller.view as? TreeTextView, editor.string.hasSuffix("@강릉 여행 확인"),
              let link = editor.textStorage?.attribute(.link, at: (editor.string as NSString).range(of: "@강릉 여행").location, effectiveRange: nil),
              editor.textView(editor, clickedOnLink: link, at: 0), current?.title == "강릉 여행"
            else { exit(186) }
          }
          NSLog("AppKit restart OK")
        } else {
          await shellRegression()
          store.save()
          guard !store.dirty, let dir = Session.demo else { exit(187) }
          do { try db.write(dir.appending(path: ".before-restart.json")) } catch { exit(188) }
        }
        exit(0)
      }
      if CommandLine.arguments.contains("--folders-only") {
        await folderRegression()
        exit(0)
      }
      if CommandLine.arguments.contains("--long-only") {
        await longRegression(reopened: CommandLine.arguments.contains("--check-reload"))
        exit(0)
      }
      if CommandLine.arguments.contains("--body-only") {
        await bodyRegression(reopened: CommandLine.arguments.contains("--check-reload"))
        exit(0)
      }
      if CommandLine.arguments.contains("--tube-check") {
        await tubeCheck()
        exit(114)
      }
      if CommandLine.arguments.contains("--extension-only") {
        await extensionRegression(reopened: CommandLine.arguments.contains("--check-reload"))
        exit(0)
      }
      if CommandLine.arguments.contains("--visual-only") {
        await visualRegression(reopened: CommandLine.arguments.contains("--check-reload"))
        exit(0)
      }
      if CommandLine.arguments.contains("--slash-only") {
        await slashRegression(reopened: CommandLine.arguments.contains("--check-reload"))
        exit(0)
      }
      if CommandLine.arguments.contains("--publication-only") {
        await publicationRegression(reopened: CommandLine.arguments.contains("--check-reload"))
        exit(0)
      }
      if CommandLine.arguments.contains("--live-only") {
        await liveRegression(reopened: CommandLine.arguments.contains("--check-reload"))
        exit(0)
      }
      if CommandLine.arguments.contains("--check-reload") {
        if !CommandLine.arguments.contains("--rich-only") {
          await extensionRegression(reopened: true)
          await bodyRegression(reopened: true)
          await longRegression(reopened: true)
          await visualRegression(reopened: true)
          await slashRegression(reopened: true)
        }
        await publicationRegression(reopened: true)
        await liveRegression(reopened: true)
        guard
          let n = db.notes.first(where: { $0.attachments.contains(where: { $0.name == "검사.bin" }) })
        else { exit(41) }
        selection = n.id
        await wait()
        guard let v = controller.view as? RichView, v.document.source == n.body,
          n.body.contains("**한글**"), n.body.contains("[x]"),
          n.attachments.first?.data == Data([0, 1, 2, 3]), v.string.contains("👩🏽‍💻 한글"),
          v.string.contains("**원본 유지**")
        else { exit(42) }
        let range = (v.string as NSString).range(of: "한글")
        guard
          let font = v.textStorage?.attribute(.font, at: range.location, effectiveRange: nil)
            as? NSFont, NSFontManager.shared.traits(of: font).contains(.boldFontMask)
        else { exit(43) }
        print(
          "Fresh process: loaded rich formatting, emoji, checklist, unsupported syntax and attachment OK"
        )
        exit(0)
      }
      if CommandLine.arguments.contains("--rich-only") {
        await richRegression()
        await liveRegression(reopened: false)
        await publicationRegression(reopened: false)
        exit(0)
      }
      mode = .split
      await wait()
      guard let note = current, let win = controller.view?.window else { exit(5) }
      func width() -> CGFloat { controller.view?.enclosingScrollView?.bounds.width ?? 0 }
      let initial = width()
      print("initial", initial, "window", win.frame.size)
      NSLog("delete")
      delete(note)
      await wait()
      NSLog("trash")
      scope = .trash
      selection = note.id
      await wait()
      guard let removed = current, removed.id == note.id, removed.deleted != nil else { exit(6) }
      NSLog("restore")
      restore(removed)
      await wait()
      guard mode == .rich, controller.view is RichView else { exit(22) }
      mode = .split
      await wait()
      let restored = width()
      print("restored", restored, "text container", controller.view?.textContainer?.size.width ?? 0)
      if abs(initial - restored) > 3 || restored < 185 { Self.failed = true }
      NSLog("folder")
      folderDialog()
      await wait()
      guard let folder = db.folders.first(where: { $0.name == "테스트 폴더" }) else { exit(7) }
      NSLog("move")
      move(note.id, to: folder.id)
      await wait()
      let saved = try! Library.read(store.url)
      guard let copy = saved.matches(.folder(folder.id)).first, copy.id == note.id,
        copy.body == note.body, copy.pinned == note.pinned
      else { exit(8) }
      print("Folder creation, move, reload OK")
      Self.testName = "하위 폴더"
      folderDialog(parent: folder.id)
      await wait()
      guard let child = db.folders.first(where: { $0.name == Self.testName }),
        child.parent == folder.id
      else { exit(9) }
      move(note.id, to: child.id)
      await wait()
      Self.testName = "고정 모음"
      folderDialog(smart: true)
      await wait()
      guard let rule = db.smart.first(where: { $0.name == Self.testName }),
        rule.conditions == [.pinned], results.contains(where: { $0.id == note.id })
      else { exit(10) }
      selection = note.id
      media = MediaTarget(note: note.id)
      await wait()
      guard win.attachedSheet != nil else { exit(11) }
      let strokes = [
        Stroke(ink: .green, width: 3, points: [.init(x: 0, y: 0), .init(x: 50, y: 50)])
      ]
      let data = try! Paper(strokes: strokes).png()
      commitMedia(
        note.id, file: Attachment(name: "그림.png", data: data, strokes: strokes), insert: false)
      media = nil
      await wait()
      guard let block = Block.parse(note.body).first(where: { $0.kind == .table }) else { exit(13) }
      var table = MarkdownTable(block)
      table.addColumn(1)
      table.addRow(1)
      table.cells[2][2] = "편집 검사"
      guard let changed = table.replacing(block, in: note.body) else { exit(14) }
      edit(note.id) { $0.body = changed }
      await wait()
      // Folder navigation now reopens drafts in the live editor.
      guard let live = controller.view as? RichView, live.document.source == changed,
        live.string.contains("편집 검사")
      else { exit(24) }
      mode = .split
      await wait()
      guard controller.view?.string == changed else { exit(15) }
      let image = NSImage(size: NSSize(width: 480, height: 120), flipped: false) { bounds in
        NSColor.white.setFill()
        bounds.fill()
        ("INKBLOT 2026" as NSString).draw(
          at: NSPoint(x: 30, y: 30),
          withAttributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black])
        return true
      }
      let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(
        using: .png, properties: [:])!
      let text = try! await OCR.read(png)
      guard text.contains("2026") else { exit(16) }
      commitMedia(
        note.id, file: Attachment(name: "영수증.png", data: png, recognized: text), insert: false)

      for _ in 0..<20 where store.dirty { await wait() }
      guard !store.dirty, store.error.isEmpty else { exit(17) }
      let reopened = try! Library.read(store.url)
      guard
        reopened.matches(.all, query: "2026").contains(where: {
          $0.id == note.id && $0.body == changed
        }), reopened.matches(.folder(child.id)).first?.attachments.first?.strokes == strokes,
        reopened.matches(.smart(rule.id)).contains(where: { $0.id == note.id })
      else { exit(12) }
      print(
        "Nested folder, smart condition, sketch sheet, stroke persistence, table editing, Vision search OK"
      )
      await richRegression()
      await liveRegression(reopened: false)
      await publicationRegression(reopened: false)
      await slashRegression(reopened: false)
      await visualRegression(reopened: false)
      await extensionRegression(reopened: false)
      await bodyRegression(reopened: false)
      await longRegression(reopened: false)
      print(Self.failed ? "FAIL" : "PASS")
      exit(Self.failed ? 1 : 0)
    }
  }
#endif

#if DEBUG
  extension Workspace {
    @MainActor func richRegression() async {
      func wait() async { try? await Task.sleep(for: .milliseconds(450)) }
      func check(_ ok: Bool, _ label: String) {
        NSLog("Rich %d %@", ok ? 1 : 0, label)
        if !ok { exit(30) }
      }
      mode = .rich
      let other =
        "\n- [ ] 항목\n| 열 | 둘 |\n| --- | --- |\n| A | B |\n\n```swift\n**원본 유지**\n```\n![image](local)"
      let attachment = Attachment(name: "검사.bin", data: Data([0, 1, 2, 3]))
      create(body: "# 제목\n👩🏽‍💻 " + other, attachments: [attachment])
      await wait()
      guard let v = controller.view as? RichView, let win = v.window, let id = selection else {
        exit(31)
      }
      win.makeFirstResponder(v)
      check(v.string.hasPrefix("제목\n👩🏽‍💻 ") && !v.string.contains("| ---"), "projection")
      let start = "제목\n👩🏽‍💻 ".utf16.count
      v.setSelectedRange(NSRange(location: start, length: 0))
      let unset = NSRange(location: NSNotFound, length: 0)
      let marked = NSRange(location: 1, length: 0)
      let before = v.document.source
      for phase in ["ㅎ", "하", "한"] {
        v.setMarkedText(phase, selectedRange: marked, replacementRange: unset)
      }
      await wait()
      check(v.hasMarkedText() && current?.body == before, "no intermediate IME commit")
      v.insertText("한", replacementRange: unset)
      v.setMarkedText("ㄱ", selectedRange: marked, replacementRange: unset)
      v.setMarkedText("그", selectedRange: marked, replacementRange: unset)
      v.setMarkedText("글", selectedRange: marked, replacementRange: unset)
      v.unmarkText()
      await wait()
      check(current?.body == "# 제목\n👩🏽‍💻 한글" + other, "Korean composition and emoji")
      let range = NSRange(location: start, length: 2)
      v.setSelectedRange(range)
      let key = NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
        windowNumber: win.windowNumber, context: nil, characters: "b",
        charactersIgnoringModifiers: "b", isARepeat: false, keyCode: 11)!
      check(v.performKeyEquivalent(with: key), "bold keyboard shortcut")
      await wait()
      let styled = "# 제목\n👩🏽‍💻 **한글**" + other
      check(current?.body == styled && v.selectedRange() == range, "selection format")
      check(v.undoManager?.canUndo == true, "undo available")
      let sent = NSApp.sendAction(
        Selector(("undo:")), to: win.isKeyWindow ? nil : win.firstResponder, from: nil)
      await wait()
      NSLog("Undo action sent %d, key window %d", sent ? 1 : 0, win.isKeyWindow ? 1 : 0)
      check(
        sent && current?.body == before.replacingOccurrences(of: "👩🏽‍💻 ", with: "👩🏽‍💻 한글"),
        "undo responder")
      let redone = NSApp.sendAction(
        Selector(("redo:")), to: win.isKeyWindow ? nil : win.firstResponder, from: nil)
      await wait()
      check(redone && current?.body == styled, "redo responder")
      v.setSelectedRange(NSRange(location: start + 2, length: 0))
      v.deleteBackward(nil)
      await wait()
      check(current?.body == styled.replacingOccurrences(of: "한글", with: "한"), "backspace")
      v.undoManager?.undo()
      await wait()
      check(current?.body == styled, "undo deletion")
      let task = v.document.rows.first { $0.task }!
      check(v.activate(task.start), "checklist")
      await wait()
      let result = styled.replacingOccurrences(of: "[ ]", with: "[x]")
      check(current?.body == result, "checklist saved")
      let grid = v.document.rows.first { $0.table != nil }!
      check(v.activate(grid.start), "table action")
      await wait()
      check(win.attachedSheet != nil, "native table sheet")
      win.attachedSheet?.cancelOperation(nil)
      await wait()
      if win.attachedSheet != nil { win.endSheet(win.attachedSheet!) }
      for m in [Mode.source, .split, .preview, .rich] {
        mode = m
        await wait()
        check(current?.body == result && current?.attachments == [attachment], m.rawValue)
      }
      guard let currentView = controller.view as? RichView else { exit(32) }
      check(
        currentView.string.contains("한글") && currentView.string.contains("**원본 유지**"), "rich return"
      )
      let disk = try! Library.read(store.url)
      let loaded = disk.notes.first { $0.id == id }
      check(
        loaded?.body == result && loaded?.attachments == [attachment], "autosave with attachment")
    }
  }
#endif
