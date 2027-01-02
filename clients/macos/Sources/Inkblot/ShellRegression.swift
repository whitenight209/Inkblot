#if DEBUG
  import AppKit

  extension Workspace {
    func shellRegression() async {
      guard isRegression, let dir = Session.demo else { exit(171) }
      func pause() async { try? await Task.sleep(for: .milliseconds(310)) }
      func check(_ ok: Bool, _ name: String) {
        NSLog("AppKit %d %@", ok ? 1 : 0, name)
        if !ok { exit(172) }
      }
      func snapshot(_ name: String) {
        guard let root = window.contentView else { return }
        root.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        if let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
          root.cacheDisplay(in: root.bounds, to: rep)
          try? rep.representation(using: .png, properties: [:])?.write(
            to: dir.appending(path: name + ".png"))
        }
      }
      NSLog("Visual dir %@", dir.path)
      NSApp.activate(ignoringOtherApps: true)
      window.makeKeyAndOrderFront(nil)
      await pause()
      if CommandLine.arguments.contains("--links-only") { await smartLinkRegression(reopened: false); return }
      if CommandLine.arguments.contains("--code-lines-only") { await codeLineRegression(); return }
      if CommandLine.arguments.contains("--folder-create-only") {
        let home = db.folders[0].id
        let before = db.matches(.folder(home)).map(\.id)
        Self.testName = "작업 기록"
        check(Action.file.filter { $0.rawValue.contains("폴더") } == [.folder], "one folder command")
        perform(.folder)
        await pause()
        guard let folder = db.folders.last, folder.name == Self.testName else { exit(172) }
        check(!Self.failed && scope == .folder(folder.id), "created folder selected")
        perform(.new)
        await pause()
        check(current?.folder == folder.id && results.count == 1, "blank note in selected folder")
        Self.testName = "오늘 기록"
        folderDialog(parent: folder.id)
        await pause()
        guard let child = db.folders.last, child.parent == folder.id else { exit(172) }
        shell.detail.create.performClick(nil)
        await pause()
        check(current?.folder == child.id && scope == .folder(child.id), "new note inside subfolder")
        check(listings.count(.folder(child.id)) == 1, "subfolder count")
        check(before == db.matches(.folder(home)).map(\.id), "home unchanged")
        return
      }
      let detail = shell.detail
      if CommandLine.arguments.contains("--tags-only") {
        let root = Folder(name: "업무", defaultTags: ["부서", "공통"])
        let child = Folder(name: "하위", parent: root.id, defaultTags: ["공통", "macOS"])
        let hidden = Folder(name: "비공개", defaultTags: ["비밀기본"])
        store.db.folders += [root, child, hidden]
        store.db.notes.append(Note(folder: hidden.id, body: "숨김 #비밀본문"))
        check(locks.lock(hidden.id, password: "test"), "lock fixture")
        check(!tagSuggestions.contains("비밀기본") && !tagSuggestions.contains("비밀본문"), "hide suggestions")
        try? setTags(["누출"], on: .folder(hidden.id))
        check(db.folders.last?.defaultTags == ["비밀기본"], "closed defaults read only")
        sidebarSelection.wrappedValue = .folder(child.id)
        create()
        await pause()
        guard let original = current, let v = detail.editor?.documentView as? TreeTextView else { exit(214) }
        check(original.assignedTags == ["부서", "공통", "macOS"] && v.string.isEmpty, "inherit once")
        check(!detail.tagStrip.isHidden, "tag strip")
        window.makeFirstResponder(v)
        func type(_ text: String) {
          for letter in text { v.insertText(String(letter), replacementRange: v.selectedRange()) }
        }
        type("테스트 #ma")
        check(v.insertionMenu?.current?.name == "macOS", "hashtag suggestions")
        guard let item = v.insertionMenu?.current else { exit(215) }
        v.choose(item)
        check(v.string == "테스트 #macOS " && v.insertionMenu == nil, "insert inline tag")
        v.undo(nil)
        check(v.string == "테스트 #ma", "undo completion")
        v.redo(nil)
        type("# ")
        check(v.insertionMenu == nil && v.string.hasSuffix("# "), "literal hash")
        type("#unlisted")
        check(v.insertionMenu == nil, "no completion for a new tag")
        await pause()
        let doc = current?.document
        guard let remove = detail.tagStrip.subviews.flatMap(\.subviews).compactMap({ $0 as? ClickButton }).first(where: { $0.title == "#부서 삭제" }) else { exit(216) }
        remove.performClick(nil)
        await pause()
        check(current?.assignedTags == ["공통", "macOS"] && current?.document == doc, "delete chip")
        let timer = Timer(timeInterval: 0.22, repeats: false) { _ in
          MainActor.assumeIsolated {
            func find(_ view: NSView) -> NSTokenField? {
              if let tags = view as? NSTokenField { return tags }
              return view.subviews.compactMap(find).first
            }
            guard let dialog = NSApp.modalWindow, let root = dialog.contentView,
              let field = find(root), let editor = field.currentEditor(),
              let button = dialog.defaultButtonCell?.controlView as? NSButton else { exit(217) }
            editor.selectAll(nil)
            editor.insertText("검토")
            button.performClick(nil)
          }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        editTags(.note(original.id))
        check(current?.assignedTags == ["검토"] && current?.document == doc, "commit last token")
        try? setTags(["최신"], on: .folder(root.id))
        duplicate(current!)
        check(current?.assignedTags == ["검토"], "duplicate preserves edits")
        create()
        check(current?.assignedTags == ["최신", "공통", "macOS"], "future defaults")
        await pause()
        sidebarSelection.wrappedValue = .tag("macOS")
        await pause()
        let side = shell.sidebar
        guard let row = (0..<side.numberOfRows).first(where: {
          (side.item(atRow: $0) as? Sidebar.Node)?.scope == .tag("검토")
        }) else { exit(218) }
        let rect = side.rect(ofRow: row)
        let point = side.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        let event = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: .command,
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        side.mouseDown(with: event)
        await pause()
        check(scope == .tags(["macOS", "검토"], any: false) && results.count == 2, "command multi filter")
        selectTags(["최신","검토"], any: true)
        await pause()
        check(results.count == 3, "any tag")
        create()
        check(current?.tags == ["최신","검토"] && current?.document.plain.isEmpty == true, "create from tags")
        return
      }
      if CommandLine.arguments.contains("--locks-only") {
        func fields(_ view: NSView) -> [NSSecureTextField] {
          if let field = view as? NSSecureTextField { return [field] }
          return view.subviews.flatMap(fields)
        }
        func reply(_ steps: [[String]], _ run: () -> Void) {
          var i = 0
          let timer = Timer(timeInterval: 0.18, repeats: true) { timer in
            MainActor.assumeIsolated {
              guard let dialog = NSApp.modalWindow, let content = dialog.contentView,
                i < steps.count else { exit(191) }
              let inputs = fields(content)
              let step = steps[i]
              check(!inputs.isEmpty && (step.isEmpty || inputs.count == step.count), "secure fields")
              for (field, text) in zip(inputs, step) { field.stringValue = text }
              i += 1
              if i == steps.count { timer.invalidate() }
              if step.isEmpty {
                dialog.cancelOperation(nil)
              } else {
                guard let button = dialog.defaultButtonCell?.controlView as? NSButton else { exit(194) }
                button.performClick(nil)
              }
            }
          }
          RunLoop.main.add(timer, forMode: .modalPanel)
          run()
          timer.invalidate()
          check(i == steps.count, "prompt count")
        }
        let parent = Folder(name: "개인")
        let child = Folder(name: "상세", parent: parent.id)
        let other = Folder(name: "업무")
        let a = Note(folder: parent.id, body: "개인 문서\n#비공개태그")
        let b = Note(folder: child.id, body: "하위 문서\n숨겨진검색어", publication: .published)
        let c = Note(folder: other.id, body: "업무 메모")
        store.db.folders += [parent, child, other]
        store.db.notes += [a,b,c]
        let password = "공용 test 🐳"
        func click(_ id: UUID) {
          let sidebar = shell.sidebar
          guard let i = (0..<sidebar.numberOfRows).first(where: {
            (sidebar.item(atRow: $0) as? Sidebar.Node)?.scope == .folder(id)
          }) else { exit(192) }
          sidebar.selectRowIndexes([i], byExtendingSelection: false)
        }
        await pause()
        click(parent.id)
        await pause()
        check(current?.id == a.id, "before lock")
        reply([[]]) { lockFolder(parent) }
        check(!locks.configured && current?.id == a.id, "cancel setup")
        reply([["", ""], [password, "abc"], [password,password]]) { lockFolder(parent) }
        lockFolder(other)
        await pause()
        snapshot("folders-locked")
        check(scope == .all && !results.contains(where: { [a.id,b.id,c.id].contains($0.id) }),
              "hide protected folders")
        check(!listings.tags.contains("비공개태그") && !shell.sidebar.folders.contains(child), "hide descendants")
        let original = current
        reply([["wrong"], []]) { click(parent.id) }
        await pause()
        check(scope == .all && current == original && locks.opened.isEmpty, "cancel restores selection")
        query = "숨겨진검색어"
        await pause()
        check(results.isEmpty && current == nil, "no search hit")
        query = ""
        await pause()
        reply([[password]]) { click(parent.id) }
        await pause()
        check(current?.id == a.id && editable, "unlock draft")
        let originalView = controller.view
        Delegate.instance.applicationDidResignActive(Notification(name: NSApplication.didResignActiveNotification))
        await pause()
        check(current?.id == a.id && !closed(parent.id) && controller.view === originalView,
          "focus change keeps unlocked folder, document and editor")
        sidebarSelection.wrappedValue = .all
        await pause()
        check(closed(parent.id) && current?.id != a.id, "leave via all")
        reply([[password]]) { click(parent.id) }
        await pause()
        click(child.id)
        await pause()
        check(current?.id == b.id && !editable, "published in subtree")
        reply([[]]) { click(other.id) }
        await pause()
        check(current?.id == b.id && closed(other.id), "cancel sibling")
        reply([[password]]) { click(other.id) }
        await pause()
        check(current?.id == c.id && closed(child.id), "shared password and relock")
        media = MediaTarget(note: c.id)
        await pause()
        check(detail.panel != nil, "open sketch")
        closeFolders()
        check(detail.relockAfterPanel && detail.panel != nil, "preserve unsaved sketch")
        if let panel = detail.panel { window.endSheet(panel) }
        await pause()
        check(scope == .all && closed(other.id) && current?.id != c.id, "relock after sketch")
        reply([[]]) { command(Notification(name: actionName, object: b.id)) }
        check(closed(child.id), "link cancel")
        reply([[password]]) { command(Notification(name: actionName, object: b.id)) }
        await pause()
        check(current?.id == b.id && scope == .folder(child.id), "link challenge")
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        check(closed(parent.id) && closed(child.id) && current?.id != b.id, "display sleep locks folders")
        check(!applySelection([a.id], to: db.folders[0].id), "batch blocked")
        reply([[password], []]) { changeFolderPassword() }
        check(locks.accepts(password), "cancel password change")
        let changed = "변경한 암호"
        reply([[password], [changed, changed]]) { changeFolderPassword() }
        check(!locks.accepts(password) && locks.accepts(changed), "change password")
        reply([[changed], [password, password]]) { changeFolderPassword() }
        reply([["wrong"], []]) { removeLock(other) }
        check(closed(other.id), "reject lock removal")
        reply([[password]]) { removeLock(other) }
        check(!closed(other.id) && closed(parent.id), "remove only one")
        gallery = true
        await pause()
        check(!shell.gallery.notes.contains(a) && !shell.gallery.notes.contains(b), "gallery")
        check(db.notes.contains(a) && db.notes.contains(b) && db.notes.contains(c), "unchanged notes")
        return
      }
      if CommandLine.arguments.contains("--todo-only") {
        for prefix in ["앞 문단\n마지막 문장 🌱", String(repeating: "긴 글입니다\n", count: 120) + "마지막", ""] {
          for suffix in ["", "\n"] {
            let body = prefix + suffix
            create(body: body)
            await pause()
            guard let todo = detail.editor?.documentView as? TreeTextView else { exit(181) }
            window.makeFirstResponder(todo)
            todo.setSelectedRange(NSRange(location: todo.string.utf16.count, length: 0))
            shell.invoke("task")
            await pause()
            let expected = body + (body.isEmpty || body.hasSuffix("\n") ? "" : "\n")
            let name = "todo-\(body.utf16.count)"
            snapshot(name)
            check(todo.string == expected && current?.body == expected + "- [ ] ", name + " retained text")
            check(todo.selectedRange() == NSRange(location: expected.utf16.count, length: 0), name + " caret")
            let cursor = window.convertFromScreen(todo.firstRect(forCharacterRange: todo.selectedRange(), actualRange: nil))
            check(todo.visibleRect.intersects(todo.convert(cursor.insetBy(dx: -1, dy: 0), from: nil)), name + " caret visible")
            todo.insertText("할 일", replacementRange: todo.selectedRange())
            await pause()
            check(current?.body == expected + "- [ ] 할 일", name + " type")
            todo.run("undo")
            todo.run("undo")
            check(current?.body == body, name + " undo")
          }
        }
        await taskDepthRegression()
        return
      }
      if CommandLine.arguments.contains("--insert-only") {
        create(body: "컴포넌트 테스트\n")
        await pause()
        guard let v = detail.editor?.documentView as? TreeTextView else { exit(182) }
        window.makeFirstResponder(v)
        v.setSelectedRange(NSRange(location: v.string.utf16.count, length: 0))
        func type(_ text: String) {
          for letter in text { v.insertText(String(letter), replacementRange: v.selectedRange()) }
        }
        func key(_ code: UInt16, _ characters: String) {
          let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: code)!
          v.keyDown(with: event)
        }
        type("/")
        await pause()
        snapshot("slash")
        check(v.insertionMenu?.items.count == InsertChoice.components.count, "slash opens")
        key(125, "\u{f701}")
        check(v.insertionMenu?.current?.action == "table", "arrow down")
        key(126, "\u{f700}")
        check(v.insertionMenu?.current?.action == "task", "arrow up")
        type("/")
        check(v.string.hasSuffix("\n/") && v.insertionMenu == nil, "literal slash")
        v.deleteBackward(nil)
        type("/todo")
        check(v.insertionMenu?.current?.action == "task", "filter todo")
        key(36, "\r")
        type("테스트")
        await pause()
        check(current?.body.hasSuffix("- [ ] 테스트") == true, "todo from slash")
        v.run("insert")
        let cursor = window.convertFromScreen(v.firstRect(forCharacterRange: v.selectedRange(), actualRange: nil))
        v.updatePlus(at: v.convert(NSPoint(x: cursor.midX, y: cursor.midY), from: nil))
        check(!v.plusButton.isHidden, "hover button")
        v.plusButton.performClick(nil)
        check(v.insertionMenu?.mode == .plus, "plus opens")
        key(53, "\u{1b}")
        check(v.insertionMenu == nil && v.string.hasSuffix("\n"), "cancel plus")
        v.updatePlus(at: v.convert(NSPoint(x: cursor.midX, y: cursor.midY), from: nil))
        v.plusButton.performClick(nil)
        type("table")
        guard let button = v.insertionMenu?.subviews.compactMap({ $0 as? ClickButton }).first else { exit(189) }
        button.performClick(nil)
        check(current?.document.content?.last?.type == "table", "plus filter and mouse selection")
        v.run("undo")
        check(v.string.hasSuffix("table"), "undo plus restores query")
        v.setSelectedRange(NSRange(location: v.string.utf16.count - 5, length: 5))
        v.deleteBackward(nil)
        type("@강릉")
        await pause()
        snapshot("mention")
        guard let target = v.insertionMenu?.current?.target else { exit(183) }
        key(36, "\r")
        check(v.string.hasSuffix("@강릉 여행"), "insert note")
        let position = (v.string as NSString).range(of: "@강릉 여행").location
        guard let link = v.textStorage?.attribute(.link, at: position, effectiveRange: nil) else { exit(184) }
        type(" 확인")
        check(v.textStorage?.attribute(.link, at: v.string.utf16.count - 1, effectiveRange: nil) == nil, "typing outside reference")
        check(v.textView(v, clickedOnLink: link, at: position) && selection == target, "navigate to referenced note")
        return
      }
      let sidebar = shell.sidebar
      check(
        sidebar.window === window && sidebar.numberOfRows >= 7 && shell.toolbar.items.count >= 10,
        "window outline toolbar")
      snapshot("main")
      let travel = db.folders.first { $0.name == "여행" }!
      let row = (0..<sidebar.numberOfRows).first {
        (sidebar.item(atRow: $0) as? Sidebar.Node)?.scope == .folder(travel.id)
      }!
      sidebar.selectRowIndexes([row], byExtendingSelection: false)
      await pause()
      check(scope == .folder(travel.id) && current?.title == "강릉 여행", "outline → editor")
      shell.invoke("gallery")
      await pause()
      check(
        gallery && shell.gallery.visibleItems().count == 1
          && shell.gallery.selectionIndexPaths.count == 1, "gallery")
      shell.invoke("gallery")
      await pause()
      shell.focusSearch()
      let field = shell.search.searchField
      field.stringValue = "서점"
      shell.controlTextDidChange(
        Notification(name: NSControl.textDidChangeNotification, object: field))
      await pause()
      check(results.count == 1 && current?.title == "주말 기록", "toolbar search")
      query = ""
      scope = .all
      await pause()
      guard let tree = detail.editor?.documentView as? TreeTextView else { exit(173) }
      let original = current!
      tree.run("table")
      await pause()
      check(current?.document != original.document, "insert table")
      snapshot("tree")
      tree.run("undo")
      await pause()
      check(current?.document == original.document, "undo table")
      create(body: "첫 문단\n문장을 제목으로 만들기 🌱\n다음 문단")
      await pause()
      guard let field = detail.editor?.documentView as? TreeTextView else { exit(174) }
      window.makeFirstResponder(field)
      let selection = (field.string as NSString).range(of: "문장을 제목으로 만들기 🌱")
      func point(_ offset: Int) -> NSPoint {
        let rect = window.convertFromScreen(field.firstRect(
          forCharacterRange: NSRange(location: offset, length: 0), actualRange: nil))
        return NSPoint(x: rect.minX + 1, y: rect.midY)
      }
      func mouse(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: p, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
      }
      let start = point(selection.location), end = point(NSMaxRange(selection))
      NSApp.postEvent(mouse(.leftMouseUp, end), atStart: true)
      NSApp.postEvent(mouse(.leftMouseDragged, end), atStart: true)
      window.sendEvent(mouse(.leftMouseDown, start))
      await pause()
      snapshot("selection")
      check(field.selectedRange() == selection, "drag Korean and emoji")
      guard let bar = field.selectionBar,
        let title = bar.buttons["title"]
      else { exit(175) }
      check(field.visibleRect.contains(bar.frame), "selection toolbar visible")
      let click = title.convert(NSPoint(x: title.bounds.midX, y: title.bounds.midY), to: nil)
      NSApp.postEvent(mouse(.leftMouseUp, click), atStart: true)
      window.sendEvent(mouse(.leftMouseDown, click))
      await pause()
      check(current?.body == "첫 문단\n# 문장을 제목으로 만들기 🌱\n다음 문단", "title click")
      field.run("undo")
      check(field.selectionBar == nil && current?.body == field.string, "undo title")
      field.setSelectedRange(NSRange(location: selection.location, length: selection.length + 1))
      check(field.selectionBar != nil, "selection without mouse")
      field.format(.heading)
      check(current?.body == "첫 문단\n## 문장을 제목으로 만들기 🌱\n다음 문단", "exclude next paragraph")
      create(body: "터미널에서 swift test 실행\nlet x = 42\nprint(x)\n다음 문단")
      await pause()
      guard let code = detail.editor?.documentView as? TreeTextView else { exit(176) }
      window.makeFirstResponder(code)
      func clickStyle(_ action: String, _ text: String) {
        code.setSelectedRange((code.string as NSString).range(of: text))
        guard let b = code.selectionBar?.buttons[action], b.isEnabled else { exit(177) }
        b.performClick(nil)
      }
      clickStyle("code", "swift test")
      check(current?.body.hasPrefix("터미널에서 `swift test` 실행") == true, "inline code")
      clickStyle("codeBlock", "let x = 42\nprint(x)\n")
      check(current?.body.hasSuffix("```\nlet x = 42\nprint(x)\n```\n다음 문단") == true, "single code block")
      await pause()
      guard let language = code.headers.first?.language else { exit(178) }
      language.selectItem(withTitle: "Swift")
      NSApp.sendAction(language.action!, to: language.target, from: language)
      await pause()
      check(current?.body.contains("```swift") == true, "language saved")
      let offset = (code.string as NSString).range(of: "let").location
      let color = code.textStorage?.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor
      check(color == .systemPurple, "Swift keyword color")
      snapshot("code")
      window.appearance = NSAppearance(named: .darkAqua)
      await pause()
      snapshot("dark")
      window.appearance = nil
      clickStyle("codeBlock", "print(x)")
      check(current?.document.content?.count == 4, "unwrap code block")
      code.run("undo")
      check(current?.document.content?[1].type == "codeBlock", "undo code block toggle")
      create(body: "```python\ndef add(x, y):\n    return x + y # 합계\n```\n\n| 언어 | 예시 |\n| --- | --- |\n| Python | 3.12 |\n| Swift | 6 |")
      await pause()
      snapshot("mixed")
      guard let python = detail.editor?.documentView as? TreeTextView else { exit(179) }
      check(python.headers.first?.language.titleOfSelectedItem == "Python", "imported language")
      check(python.headers.first?.frame.minY ?? -1 >= 0, "first block header")
      create(body: "메모\n")
      await pause()
      guard let empty = detail.editor?.documentView as? TreeTextView else { exit(180) }
      window.makeFirstResponder(empty)
      empty.setSelectedRange(NSRange(location: empty.string.utf16.count, length: 0))
      empty.run("codeBlock")
      await pause()
      snapshot("empty")
      check(empty.headers.first?.isHidden == false, "blank code language")
      empty.headers.first?.choose?("javascript")
      empty.insertText("const n = 7", replacementRange: empty.selectedRange())
      await pause()
      check(current?.body.contains("```javascript\nconst n = 7") == true, "type into empty code")
      snapshot("typed")
      NSLog("AppKit shell OK")
    }
  }
#endif
