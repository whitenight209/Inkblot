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
      let detail = shell.detail
      guard let tree = detail.editor?.documentView as? TreeTextView else { exit(173) }
      let original = current!
      tree.run("table")
      await pause()
      check(current?.document != original.document, "insert table")
      snapshot("tree")
      tree.run("undo")
      await pause()
      check(current?.document == original.document, "undo table")
      NSLog("AppKit shell OK")
    }
  }
#endif
