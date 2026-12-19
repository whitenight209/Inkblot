#if DEBUG
  import AppKit
  extension Workspace {
    @MainActor func bodyRegression(reopened: Bool) async {
      guard isRegression else { exit(124) }
      func pause(_ ms: Int = 400) async { try? await Task.sleep(for: .milliseconds(ms)) }
      var failures = 0
      scope = .all
      _ = NSApp.setActivationPolicy(.regular)
      NSApp.activate(ignoringOtherApps: true)
      for m in [Mode.rich, .source] {
        let base = "Body " + m.rawValue + "\n"
        let final = base + "a!def?\n한🙂"
        if reopened {
          selection = db.notes.first { $0.body == final }?.id
        } else {
          create(body: base)
        }
        await pause()
        mode = m
        await pause()
        guard let v = controller.view, let w = v.window, let root = w.contentView,
          m == .rich ? v is RichView : v is SourceTextView
        else { exit(125) }
        if reopened {
          guard v.string == final && current?.body == final else { exit(126) }
          NSLog("Body reload %@", m.rawValue)
          continue
        }
        w.makeKeyAndOrderFront(nil)
        await pause()
        let native = NSTextView(frame: NSRect(x: 10, y: 10, width: 300, height: 80))
        native.isRichText = false
        native.allowsUndo = true
        native.string = base
        root.addSubview(native)
        for field in [native, v] {
          let name = field === native ? "AppKit" : m.rawValue
          w.makeFirstResponder(field)
          let n = base.utf16.count
          func select(_ i: Int, _ len: Int = 0) {
            field.setSelectedRange(NSRange(location: n + i, length: len))
          }
          func key(_ c: String, _ k: UInt16, _ flags: NSEvent.ModifierFlags = []) async {
            guard NSApp.isActive && w.isKeyWindow && w.firstResponder === field else {
              NSLog("Body focus lost %@", name)
              exit(127)
            }
            for kind in [NSEvent.EventType.keyDown, .keyUp] {
              NSApp.sendEvent(
                NSEvent.keyEvent(
                  with: kind, location: .zero, modifierFlags: flags,
                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                  context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false,
                  keyCode: k)!)
            }
            await pause(65)
          }
          func verify(_ label: String, _ expected: String, _ pos: Int, _ length: Int = 0) {
            let ok =
              field.string == base + expected
              && field.selectedRange() == NSRange(location: n + pos, length: length)
            NSLog(
              "Body %@ %@ %d %@ %@", name, label, ok ? 1 : 0,
              String(reflecting: String(field.string.dropFirst(base.count))),
              NSStringFromRange(field.selectedRange()))
            if !ok { failures += 1 }
          }
          func cycle(_ label: String, _ before: String, _ pos: Int, _ length: Int = 0) async {
            let after = String(field.string.dropFirst(base.count))
            let end = field.selectedRange()
            if field === native {
              field.undoManager?.undo()
              await pause(65)
            } else {
              await key("z", 6, .command)
            }
            if field === native && label == "return" {
              verify(label, "a!def", 5)
            } else if field === native && label == "emoji" {
              verify(label, "a!def?\n", 7)
            } else {
              verify(label, before, pos, length)
            }
            if field === native {
              field.undoManager?.redo()
              await pause(65)
            } else {
              await key("Z", 6, [.command, .shift])
            }
            verify(label + " redo", after, end.location - n, end.length)
          }
          select(0)
          for (c, k) in zip("abcdef", [0, 11, 8, 2, 14, 3]) { await key(String(c), UInt16(k)) }
          verify("typed", "abcdef", 6)
          await cycle("run", "", 0)
          select(2)
          await key("x", 7)
          await cycle("move", "abcdef", 2)
          select(1, 3)
          await key("x", 7)
          await cycle("replace", "abxcdef", 1, 3)
          select(1, 1)
          await key("\u{7f}", 51)
          await cycle("delete", "axdef", 1, 1)
          select(1)
          let pb = NSPasteboard.withUniqueName()
          pb.setString("!", forType: .string)
          if let rich = field as? RichView {
            _ = rich.pastePlain(pb)
          } else {
            _ = field.readSelection(from: pb, type: .string)
          }
          pb.releaseGlobally()
          await pause(80)
          await cycle("paste", "adef", 1)
          select(5)
          await key("?", 44, .shift)
          await key("\r", 36)
          await cycle("return", "a!def?", 6)
          let un = NSRange(location: NSNotFound, length: 0)
          field.setMarkedText(
            "ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: un)
          await pause(80)
          field.insertText("한", replacementRange: un)
          await pause(80)
          field.insertText("🙂", replacementRange: field.selectedRange())
          await pause(80)
          await cycle("emoji", "a!def?\n한", 8)
          verify("end", "a!def?\n한🙂", 10)
          if field === native { native.removeFromSuperview() }
        }
        await pause(850)
        if current?.body != final || store.dirty {
          NSLog("Body save failed %@", m.rawValue)
          failures += 1
        }
      }
      mode = .rich
      await pause()
      if failures > 0 {
        NSLog("Body failures %d", failures)
        exit(128)
      }
    }
  }
#endif
#if DEBUG
  extension Workspace {
    @MainActor func longRegression(reopened: Bool) async {
      guard isRegression else { exit(129) }
      func wait(_ ms: Int = 600) async { try? await Task.sleep(for: .milliseconds(ms)) }
      func find(_ view: NSView) -> BlockTextView? {
        if let v = view as? BlockTextView { return v }
        return view.subviews.compactMap { find($0) }.first
      }
      let prefix = "# Long fixture\n"
      var code = Embed.starter(.code)
      let lines = String(repeating: "let sample = 123 // 한글🙂\n", count: 1200)
      let quotes = String(repeating: "\"", count: 3)
      code.detail = "let head = 1\n" + lines + "/*\n" + lines + "let commented = 3\n" + lines
      code.detail +=
        "*/\nlet real = 4\nlet s = " + quotes + "\n" + lines + "let literal = 5\n" + lines
      code.detail += quotes + "\nlet tail = 6"
      if reopened { code.detail += "7" }
      let body = prefix + code.source + "\n"
      scope = .all
      mode = .rich
      if reopened { selection = db.notes.first { $0.body == body }?.id } else { create(body: body) }
      await wait()
      guard let rich = controller.view as? RichView, let w = rich.window,
        let index = rich.document.rows.firstIndex(where: { $0.embed?.kind == .code }),
        rich.document.source == body
      else {
        NSLog("Long source missing")
        exit(130)
      }
      rich.editBlock(index, item: code)
      await wait()
      guard let sheet = w.attachedSheet, let root = sheet.contentView, let v = find(root),
        v.string == code.detail, v.isEditable
      else { exit(131) }
      _ = NSApp.setActivationPolicy(.regular)
      NSApp.activate(ignoringOtherApps: true)
      sheet.makeKeyAndOrderFront(nil)
      sheet.makeFirstResponder(v)
      await wait(250)
      let raw = v.string as NSString
      for (needle, expected) in [
        ("let head", NSColor.systemPurple), ("let commented", .secondaryLabelColor),
        ("let real", .systemPurple), ("let literal", .systemRed), ("let tail", .systemPurple),
        ("let commented", .secondaryLabelColor), ("let head", .systemPurple),
        ("let tail", .systemPurple),
      ] {
        let r = raw.range(of: needle)
        let old = v.selectedRange()
        let start = ProcessInfo.processInfo.systemUptime
        v.scrollRangeToVisible(r)
        sheet.displayIfNeeded()
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
        await wait(100)
        guard let area = SyntaxColor.viewport(v, length: raw.length) else { exit(132) }
        let color =
          v.layoutManager?.temporaryAttribute(
            .foregroundColor, atCharacterIndex: r.location, effectiveRange: nil) as? NSColor
        NSLog(
          "Long %@ scroll %.2f ms visible %@ target %d color %d", needle, elapsed,
          NSStringFromRange(area.visible), r.location, color == expected ? 1 : 0)
        guard NSLocationInRange(r.location, area.visible), color == expected,
          old == v.selectedRange(),
          sheet.isKeyWindow && sheet.firstResponder === v && NSApp.isActive
        else { exit(133) }
      }
      if !reopened {
        let end = NSRange(location: raw.length, length: 0)
        v.setSelectedRange(end)
        var costs = [Double]()
        for _ in 0..<6 {
          let start = ProcessInfo.processInfo.systemUptime
          v.insertText("7", replacementRange: v.selectedRange())
          let mid = ProcessInfo.processInfo.systemUptime
          sheet.displayIfNeeded()
          NSLog(
            "Cost insert %.2f display %.2f", (mid - start) * 1000,
            (ProcessInfo.processInfo.systemUptime - mid) * 1000)
          costs.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
          await wait(60)
          v.undo(nil)
          guard v.string == code.detail && v.selectedRange() == end else { exit(134) }
          await wait(60)
        }
        NSLog("Long %d UTF16 insertion+display ms %@", raw.length, String(describing: costs))
        v.redo(nil)
        code.detail += "7"
        guard v.string == code.detail else { exit(135) }
        NotificationCenter.default.post(name: Notification.Name("RegressionApply"), object: nil)
        await wait(1200)
        guard current?.body == prefix + code.source + "\n", !store.dirty else { exit(136) }
      } else {
        controller.embedRequest = nil
        await wait()
      }
      NSLog("Long pass reopened %d", reopened ? 1 : 0)
    }
  }
#endif
