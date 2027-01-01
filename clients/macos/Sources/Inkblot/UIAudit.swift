#if DEBUG
  import AppKit
  import ScreenCaptureKit

  extension Workspace {
    func auditUI() async {
      guard isRegression, let directory = Session.demo else { exit(201) }
      NSLog("Visual dir %@", directory.path)
      NSApp.activate(ignoringOtherApps: true)
      window.makeKeyAndOrderFront(nil)
      func settle() async { try? await Task.sleep(for: .milliseconds(260)) }
      func shot(_ name: String, _ other: NSWindow? = nil) async {
        await settle()
        let host = other ?? window
        host.contentView?.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        if #available(macOS 14.4, *) {
          for attempt in 1...3 {
            do {
              let mine = try await SCShareableContent.currentProcess
              guard
                let target = mine.windows.first(where: { Int($0.windowID) == host.windowNumber })
              else {
                NSLog("Missing %@", name)
                return
              }
              let filter = SCContentFilter(desktopIndependentWindow: target)
              let config = SCStreamConfiguration()
              config.showsCursor = false
              config.width = Int(host.frame.width * host.backingScaleFactor)
              config.height = Int(host.frame.height * host.backingScaleFactor)
              config.ignoreShadowsSingleWindow = true
              let image = try await SCScreenshotManager.captureImage(
                contentFilter: filter, configuration: config)
              try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: directory.appending(path: name + ".png"))
              return
            } catch {
              if attempt == 3 {
                // ScreenCaptureKit can reject a sheet while it is attached.
                // Capture the actual rendered AppKit content in that case.
                if let view = other?.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                  view.cacheDisplay(in: view.bounds, to: rep)
                  if let data = rep.representation(using: .png, properties: [:]),
                    (try? data.write(to: directory.appending(path: name + ".png"))) != nil {
                    NSLog("AppKit sheet capture %@", name)
                    return
                  }
                }
                NSLog("Capture failed %@ %@", name, error.localizedDescription)
              }
              await settle()
            }
          }
        }
      }
      let parent = Folder(name: "회사 프로젝트")
      let child = Folder(name: "디자인", parent: parent.id)
      let deep = Folder(name: "아이콘 및 디자인 시스템을 위한 아주 긴 폴더명", parent: child.id)
      let sibling = Folder(name: "아이디어", parent: parent.id)
      let extra = Folder(name: "그룹")
      store.db.folders += [
        parent, child, deep, sibling, extra, Folder(name: "메모함", parent: extra.id),
      ]
      store.db.notes.append(Note(folder: deep.id, body: "아이콘\n설명", publication: .published))
      collapsed.insert(extra.id)
      let locked = Folder(name: "잠긴 자료실")
      store.db.folders.append(locked)
      store.db.folders += (0..<22).map { Folder(name: "문서 보관함 \($0)") }
      store.db.notes += (0..<108).map { Note(folder: locked.id, body: "비공개 \($0)") }
      store.db.notes.append(Note(folder: locked.id, body: "삭제", deleted: Date()))
      locks.lock(locked.id, password: "test only")
      window.titleVisibility = .hidden
      await shot("main")
      let side = shell.sidebar
      func check(_ value: Bool, _ issue: String) {
        if !value {
          NSLog("FAIL %@", issue)
          exit(202)
        }
      }
      func inspectSidebar() {
        var right: CGFloat?
        var levels: [Int: CGFloat] = [:]
        var arrows = 0
        for i in 0..<min(14, side.numberOfRows) {
          guard let row = side.rowView(atRow: i, makeIfNecessary: true),
            let cell = side.view(atColumn: 0, row: i, makeIfNecessary: true) as? SidebarCell,
            let label = cell.textField, let icon = cell.imageView
          else { continue }
          row.layoutSubtreeIfNeeded()
          let name = label.stringValue
          let text = label.convert(label.bounds, to: row)
          let symbol = icon.convert(icon.bounds, to: row)
          let count = cell.count.convert(cell.count.bounds, to: row)
          let mid = row.bounds.midY
          if row.bounds.width < 1 { continue }
          check(abs(text.midY - mid) <= 0.5 && abs(symbol.midY - mid) <= 0.5, "row mid " + name)
          check(symbol.maxX <= text.minX && text.maxX <= count.minX, "row overlap " + name)
          if !cell.count.isHidden {
            check(
              abs(count.midY - mid) < 1 && abs(count.maxX - (right ?? count.maxX)) < 1,
              "counts " + name)
            check(count.width >= cell.count.intrinsicContentSize.width + 8, "glyph padding " + name)
            check(count.maxX <= row.bounds.maxX - 12, "scroller clearance " + name)
            if name == locked.name {
              check(cell.count.stringValue == "108" && closed(locked.id), "locked count")
            }
            right = count.maxX
          }
          let level = side.level(forRow: i)
          check(abs((levels[level] ?? text.minX) - text.minX) <= 0.5, "indent " + name)
          levels[level] = text.minX
          for button in row.subviews.compactMap({ $0 as? NSButton }) {
            arrows += 1
            let image = button.subviews.first ?? button
            let rect = image.convert(image.bounds, to: row)
            check(abs(rect.midY - mid) <= 0.5 && rect.maxX <= symbol.minX, "arrow " + name)
          }
        }
        NSLog("Aligned %d rows, %d disclosures", side.numberOfRows, arrows)
        check(arrows >= 2, "missing disclosures")
      }
      inspectSidebar()
      func menu(_ title: String) -> NSMenu {
        guard let menu = NSApp.mainMenu?.item(withTitle: title)?.submenu else { exit(204) }
        Delegate.instance.menuNeedsUpdate(menu)
        return menu
      }
      check(menu("삽입").item(withTitle: "표")?.isEnabled == true, "insert menu")
      check(menu("파일").item(withTitle: Action.attach.rawValue)?.isEnabled == true, "file menu")
      check(side.counts[.folder(locked.id)] == 108, "locked count cache")
      check(!results.contains { $0.folder == locked.id }, "locked contents")
      let folder = side.roots.first { $0.scope == .folder(parent.id) }!
      side.collapseItem(folder)
      await settle()
      inspectSidebar()
      side.expandItem(folder)
      await settle()
      inspectSidebar()
      if CommandLine.arguments.contains("--quick") { return }
      for dark in [false, true] {
        let suffix = dark ? "dark" : "light"
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.appearance = appearance
        sidebarSelection.wrappedValue = .all
        selection = db.notes.first?.id
        for width in [850, 1160, 1440] {
          window.setContentSize(NSSize(width: width, height: width == 850 ? 500 : 740))
          window.center()
          if width == 850 { side.scroll.flashScrollers() }
          await shot("\(suffix)-\(width)")
          inspectSidebar()
          gallery = true
          await shot("gallery-\(suffix)-\(width)")
          gallery = false
        }
        window.setContentSize(NSSize(width: 1160, height: 740))
        await settle()
        window.center()
        let column = shell.splitViewItems[0]
        let list = shell.splitViewItems[1]
        column.maximumThickness = column.minimumThickness
        list.minimumThickness = 460
        await settle()
        NSLog("Grid sidebar %.1f list %.1f", side.bounds.width, shell.center.bounds.width)
        gallery = true
        await shot("grid-\(suffix)")
        inspectSidebar()
        gallery = false
        check(side.bounds.width <= 184 && shell.center.bounds.width >= 459, "test widths")
        column.maximumThickness = 350
        list.minimumThickness = 215
        list.maximumThickness = 270
        column.minimumThickness = 200
        await settle()
        column.minimumThickness = 184
        list.maximumThickness = 500
        sidebarSelection.wrappedValue = .folder(deep.id)
        await shot("published-\(suffix)")
        check(menu("삽입").item(withTitle: "표")?.isEnabled == false, "published insert")
        sidebarSelection.wrappedValue = .trash
        await shot("trash-\(suffix)")
        sidebarSelection.wrappedValue = .all
        query = "없는결과123"
        await shot("search-\(suffix)")
        check(
          menu("파일").item(withTitle: Action.export.rawValue)?.isEnabled == false, "empty export")
        check(menu("포맷").item(withTitle: Style.bold.rawValue)?.isEnabled == false, "empty format")
        query = ""
        sidebarSelection.wrappedValue = .folder(sibling.id)
        await shot("blank-\(suffix)")
        sidebarSelection.wrappedValue = .all
        create(
          body:
            "## 프로젝트 진행 상황\n`swift test` 실행 후 확인하세요.\n- [x] 검토 완료\n- [ ] 테스트 작성\n\n```swift\nlet steps = 42\nprint(steps) // 출력\n```\n\n| 언어 | 버전 | 상태 |\n| --- | --- | --- |\n| Python | 3.12 | 완료 |\n| Swift | 6 | 개발 중 |\n\n"
        )
        await shot("components-\(suffix)")
        guard let tree = controller.view as? TreeTextView else { exit(203) }
        window.makeFirstResponder(tree)
        let source = tree.string as NSString
        let caret = source.range(of: "3.12").location
        tree.setSelectedRange(NSRange(location: caret, length: 0))
        await shot("table-\(suffix)")
        check(
          menu("삽입").item(withTitle: "표 편집")?.submenu?.item(withTitle: "행 삭제") != nil,
          "table actions")
        let buttons = tree.tableButtons.filter { !$0.isHidden }
        check(buttons.count == 8, "table controls")
        let xs = buttons.suffix(4).map { $0.frame.midX }
        let ys = buttons.prefix(4).map { $0.frame.midY }
        check(abs(xs[0] - (tree.textContainerOrigin.x - 10)) < 0.5, "first column boundary")
        check(abs(xs[3] - (tree.bounds.width - xs[0])) < 0.5, "last column boundary")
        let step = (tree.bounds.width - 2 * tree.textContainerOrigin.x) / 3
        for i in 1...2 { check(abs(xs[i] - xs[0] - CGFloat(i) * step) < 0.5, "column rule") }
        check(ys == ys.sorted() && Set(ys).count == 4, "row boundaries")
        for button in buttons {
          check(
            tree.visibleRect.contains(button.frame),
            "plus clipped " + NSStringFromRect(button.frame))
        }
        let original = current?.document
        buttons[1].performClick(nil)
        await settle()
        check(tree.tableButtons.count == 9, "add row")
        tree.run("undo")
        await settle()
        check(current?.document == original, "undo add row")
        tree.tableButtons[5].performClick(nil)
        await settle()
        check(tree.tableButtons.count == 9, "add column")
        let editMenu = NSMenu()
        check(tree.tableCommands(editMenu), "table menu")
        let deleteIndex = editMenu.indexOfItem(withTitle: "열 삭제")
        check(deleteIndex >= 0, "delete column command")
        editMenu.performActionForItem(at: deleteIndex)
        await settle()
        check(current?.document == original, "delete newly inserted column")
        tree.setSelectedRange((tree.string as NSString).range(of: "실행 후 확인하세요"))
        await shot("selection-\(suffix)")
        tree.setSelectedRange(NSRange(location: tree.string.utf16.count, length: 0))
        tree.insertText("/", replacementRange: tree.selectedRange())
        await shot("slash-\(suffix)")
        tree.deleteBackward(nil)
        tree.insertText("@", replacementRange: tree.selectedRange())
        await shot("mention-\(suffix)")
        tree.deleteBackward(nil)
        media = current.map { MediaTarget(note: $0.id) }
        await settle()
        if let sheet = shell.detail.panel {
          sheet.appearance = appearance
          await shot("sketch-\(suffix)", sheet)
          window.endSheet(sheet)
          await settle()
        }
        exporting = current
        await settle()
        if let sheet = shell.detail.panel {
          sheet.appearance = appearance
          await shot("export-\(suffix)", sheet)
          window.endSheet(sheet)
          await settle()
        }
        openPreferences()
        if let panel = settingsWindow {
          panel.appearance = appearance
          await shot("settings-\(suffix)", panel)
          panel.close()
        }
        window.makeKeyAndOrderFront(nil)
        create(body: String(repeating: "긴 문장\n", count: 48))
        await settle()
        guard let last = controller.view as? TreeTextView else { exit(203) }
        window.makeFirstResponder(last)
        last.setSelectedRange(NSRange(location: last.string.utf16.count, length: 0))
        last.run("table")
        await settle()
        last.scrollToEndOfDocument(nil)
        await shot("end-table-\(suffix)")
        check(last.tableButtons.count == 6, "empty table")
        check(
          last.tableButtons.allSatisfy { last.visibleRect.contains($0.frame) },
          "end of document controls")
        guard let note = current else { exit(206) }
        try? setTags(["업무", "개발", "Inkblot", "macOS", "접근성", "기획", "사용자경험", "디자인시스템"], on: .note(note.id))
        for width in [850, 1160] {
          window.setContentSize(NSSize(width: width, height: 610))
          window.center()
          for scroll in [side.scroll, shell.list, shell.detail.editor, shell.gallery.scroll] {
            check(scroll?.verticalScroller?.controlSize == .small, "small scroller")
          }
          await shot("tags-\(suffix)-\(width)")
          let strip = shell.detail.tagStrip
          let frames = strip.subviews.filter { !$0.isHidden }.map(\.frame).sorted { $0.minX < $1.minX }
          check(!frames.isEmpty && frames.allSatisfy(strip.bounds.contains), "tag strip clipped")
          check(zip(frames,frames.dropFirst()).allSatisfy { $0.maxX <= $1.minX }, "tag overlap")
        }
        try? setTags([], on: .note(note.id))
      }
      NSLog("UI audit OK")
    }
  }
#endif
