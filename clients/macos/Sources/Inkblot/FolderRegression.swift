#if DEBUG
  import AppKit
  extension Workspace {
    static func folderFixture() -> Library {
      var sample = Library()
      sample.folders = (0..<16).map { Folder(name: "Group \($0)") }
      let base = Calendar.current.startOfDay(for: Date()).addingTimeInterval(120)
      let tail = String(repeating: "여기는 긴 본문입니다. 여러 줄을 포함합니다.\n", count: 18)

      sample.smart = [Smart(name: "할 일", query: "", conditions: [.task])]
      for (i, f) in sample.folders.enumerated() {
        for j in 0..<(20 + i) {
          var body = "# Group \(i) - \(j)\n- [ ] 내용 #확인\n두 번째 줄\n세 번째 줄\n" + (j == 0 ? "" : tail)
          if CommandLine.arguments.contains("--async-only"), i == 1, j == 0 {
            body += String(repeating: tail, count: 40)
          }
          sample.notes.append(
            Note(folder: f.id, body: body, updated: base.addingTimeInterval(-Double(j))))
        }
      }
      return sample
    }
    @MainActor func folderRegression() async {
      func tables(_ view: NSView) -> [NSTableView] {
        if let t = view as? NSTableView { return [t] }
        return view.subviews.flatMap { tables($0) }
      }
      guard isRegression else { exit(141) }
      func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
      let reopened = CommandLine.arguments.contains("--check-reload")
      guard let root = controller.view?.window?.contentView,
        let table = tables(root).first(where: { $0.numberOfRows > 40 })
      else { exit(146) }
      if CommandLine.arguments.contains("--async-only") {
        if reopened {
          guard current?.body.hasPrefix("# 입력🙂Group 2 - 0") == true,
            (controller.view as? RichView)?.document.source == current?.body,
            db.notes.contains(where: { $0.title == "Group 1 - 0" })
          else { exit(159) }
          NSLog("Async saved edit reopened in the correct note")
          return
        }
        let slow = results[1]
        let fast = results[2]
        NSLog("Slow %@ fast %@", slow.title, fast.title)
        let start = ProcessInfo.processInfo.systemUptime
        weak var slowPanel: OpeningIndicator?
        OpeningIndicator.onDisplay = { [self] panel in
          if table.selectedRow == 2 && selection == slow.id {
            slowPanel = panel
            NSLog(
              "Slow selected + progress %.2f ms",
              (ProcessInfo.processInfo.systemUptime - start) * 1000)
          }
        }
        table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        await pause(120)
        NSLog(
          "Pending %d editable %d selected %d table %d",
          (controller.view as? RichView)?.preparing == true ? 1 : 0,
          controller.view?.isEditable == true ? 1 : 0, selection == slow.id ? 1 : 0,
          table.selectedRow)
        OpeningIndicator.onDisplay = nil
        guard slowPanel?.visibleAndCentered == true, let pending = controller.view as? RichView,
          pending.string.isEmpty, pending.preparing,
          !pending.isEditable, selection == slow.id, table.selectedRow == 2
        else { exit(153) }
        table.selectRowIndexes(IndexSet(integer: 3), byExtendingSelection: false)
        for _ in 0..<80 {
          if let v = controller.view as? RichView, v.document.source == fast.body, v.isEditable {
            break
          }
          await pause(5)
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        guard slowPanel?.window == nil, elapsed < 0.65, selection == fast.id,
          let editor = controller.view as? RichView,
          editor.document.source == fast.body, editor.isEditable
        else { exit(154) }
        NSLog("Async ready in %.1f ms during 650ms load", elapsed * 1000)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.insertText("입력🙂", replacementRange: editor.selectedRange())
        await pause(750)
        guard current?.body.hasPrefix("# 입력🙂") == true,
          db.notes.first(where: { $0.id == slow.id }) == slow
        else { exit(155) }
        editor.undo(nil)
        await pause(120)
        guard current?.body == fast.body else { exit(156) }
        editor.redo(nil)
        await pause(150)
        guard current?.body.hasPrefix("# 입력🙂Group 2 - 0") == true else { exit(160) }
        store.save()
        query = "NoMatch"
        await pause(25)
        query = "Group 12 - 4"
        await pause(500)
        guard results == db.matches(.all, query: query), !results.isEmpty else { exit(157) }
        query = ""
        await pause(100)
        guard results.count == db.notes.count else { exit(158) }
        NSLog("Async latest selection, typing, undo and search OK")
        return
      }
      if CommandLine.arguments.contains("--selection-only") {
        guard let window = table.window else { exit(149) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        await pause(250)
        func click(_ view: NSView, _ p: NSPoint) {
          let location = view.convert(p, to: nil)
          func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(
              with: type, location: location, modifierFlags: [],
              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
              context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
          }
          NSApp.postEvent(event(.leftMouseUp), atStart: true)
          view.mouseDown(with: event(.leftMouseDown))
        }
        for i in 0..<12 {
          let row = 2 + i % 4
          let target = results[row - 1]
          let focus = i % 2 == 1
          window.makeFirstResponder(focus ? controller.view : nil)
          await pause(55)
          let cached = controller.cache.lookup(target.body) != nil
          let rect = table.rect(ofRow: row)
          guard
            let nativeRow = table.rowView(atRow: row, makeIfNecessary: true) as? NoteSelectionRow
          else { exit(163) }
          var paint: Double?
          let start = ProcessInfo.processInfo.systemUptime
          nativeRow.selectionDrawn = { [self] in
            if paint == nil {
              guard selection != target.id, table.selectedRow == row else { exit(164) }
              paint = ProcessInfo.processInfo.systemUptime - start
            }
          }
          var progress: Double?
          OpeningIndicator.onDisplay = { [self] panel in
            guard table.selectedRow == row, selection == target.id, panel.window === window,
              panel.visibleAndCentered, panel.visibleRect.width > 200,
              panel.visibleRect.height > 100, let editor = controller.view as? RichView,
              editor.preparing, !editor.isEditable, editor.string.isEmpty
            else { exit(161) }
            progress = ProcessInfo.processInfo.systemUptime - start
          }
          click(table, NSPoint(x: rect.midX, y: rect.midY))
          let dispatch = ProcessInfo.processInfo.systemUptime - start
          while selection != target.id
            || (controller.view as? RichView)?.document.source != target.body
          {
            if ProcessInfo.processInfo.systemUptime - start > 3 {
              NSLog("selection timeout row %d got %d", row, table.selectedRow)
              exit(150)
            }
            await pause(1)
          }
          window.displayIfNeeded()
          OpeningIndicator.onDisplay = nil
          nativeRow.selectionDrawn = nil
          guard let paint, cached == (progress == nil) else { exit(162) }
          NSLog("Native selection %d paint %.2f ms cached %d", row, paint * 1000, cached ? 1 : 0)
          let end = ProcessInfo.processInfo.systemUptime
          guard let editor = controller.view as? RichView, table.selectedRow == row else {
            exit(151)
          }
          window.makeFirstResponder(editor)
          click(editor, NSPoint(x: 80, y: 23))
          await pause(1)
          window.displayIfNeeded()
          NSLog(
            "select focus %d dispatch %.2f ready %.2f caret %.2f", focus ? 1 : 0, dispatch * 1000,
            (end - start) * 1000, (ProcessInfo.processInfo.systemUptime - end) * 1000)
          guard window.firstResponder === editor else { exit(152) }
        }
        guard let native = table as? NotesTable else { exit(165) }
        window.makeFirstResponder(table)
        let down = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil,
          characters: "\u{f701}", charactersIgnoringModifiers: "\u{f701}", isARepeat: false,
          keyCode: 125)!
        native.keyDown(with: down)
        await pause(170)
        guard table.selectedRow == 6, selection == results[5].id else { exit(166) }
        let rect = table.rect(ofRow: 3)
        let event = NSEvent.mouseEvent(
          with: .rightMouseDown,
          location: table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil),
          modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: window.windowNumber,
          context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        guard let menu = table.menu(for: event), menu.item(withTitle: "메모 고정") != nil,
          menu.item(withTitle: "다음으로 이동")?.submenu?.items.count == db.folders.count,
          let payload = native.tableView(table, pasteboardWriterForRow: 3) as? NSString,
          payload as String == results[2].id.uuidString,
          let cell = table.view(atColumn: 0, row: 3, makeIfNecessary: false),
          cell.bounds.width > 155,
          cell.subviews.compactMap({ $0 as? NSTextField }).contains(where: {
            $0.stringValue == results[2].title && $0.frame.width > 80
          })
        else { exit(167) }
        for row in [2, 3, 4] {
          table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        await pause(200)
        guard table.selectedRow == 4, selection == results[3].id,
          (controller.view as? RichView)?.document.source == results[3].body
        else { exit(168) }
        NSLog("Native keyboard, menu, cell width, drag payload and latest selection OK")
        return
      }
      for _ in 0..<8 {
        let before = table.numberOfRows
        if before == db.notes.count + 1 { break }
        table.scrollRowToVisible(before - 1)
        for _ in 0..<40 {
          await pause(25)
          if table.numberOfRows > before { break }
        }
        NSLog("folder paging %d -> %d", before, table.numberOfRows)
        guard table.numberOfRows > before else { exit(147) }
      }
      guard table.numberOfRows == db.notes.count + 1 else { exit(148) }
      let folders = db.folders
      guard folders.count == 16 else { exit(142) }
      sidebarSelection.wrappedValue = .folder(folders[0].id)
      await pause(650)
      var times = [Double]()
      for i in [1, 2, 3, 4, 5, 1, 2, 3, 4, 5] {
        let start = ProcessInfo.processInfo.systemUptime
        sidebarSelection.wrappedValue = .folder(folders[i].id)
        let expected = "Group \(i) - 0"
        while true {
          await pause(2)
          if let v = controller.view as? TreeTextView, let w = v.window,
            v.string.hasPrefix(expected), current?.folder == folders[i].id
          {
            w.displayIfNeeded()
            let rows = tables(w.contentView!).map { $0.numberOfRows }
            // Includes one header in the generated one-day folder.
            guard rows.contains(21 + i) else { exit(145) }
            break
          }
          if ProcessInfo.processInfo.systemUptime - start > 8 {
            NSLog("folder timeout %d", i)
            exit(143)
          }
        }
        let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
        times.append(ms)
        guard results.count == 20 + i, results.first?.id == selection else { exit(144) }
        NSLog("folder %d %.2f ms", i, ms)
        await pause(60)
      }
      let sorted = times.sorted()
      NSLog(
        "Folder timing notes %d reload %d median %.2f ms max %.2f ms", db.notes.count,
        reopened ? 1 : 0, (sorted[4] + sorted[5]) / 2, sorted[9])
    }
  }
#endif
