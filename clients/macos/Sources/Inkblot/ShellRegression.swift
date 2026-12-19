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
      detail.modes.selectedSegment = 2
      detail.modes.performClick(nil)
      detail.modes.selectedSegment = 2
      detail.pickPaneMode()
      await pause()
      check(
        detail.split != nil && (detail.editor?.bounds.width ?? 0) > 230
          && detail.preview?.rows.isEmpty == false, "split preview")
      snapshot("split")
      mode = .rich
      await pause()
      let original = current!
      let block = Block.parse(original.body).first { $0.kind == .table }!
      detail.table = block
      await pause()
      guard let table = window.attachedSheet as? TableEditor else { exit(173) }
      table.fields[1][0].stringValue = "보존"
      table.cancel.performClick(nil)
      await pause()
      check(current == original && window.attachedSheet == nil, "table cancel")
      let request = EmbedRequest(item: Embed.starter(.grid), existing: false, save: { _ in })
      controller.embedRequest = request
      await pause()
      guard let grid = window.attachedSheet as? EmbedPanel else { exit(174) }
      grid.cellInput.stringValue = "병합 테스트"
      grid.across.selectItem(at: 1)
      grid.merge(false)
      check(
        grid.grid?.grid.span(0, 1).across == 2 && grid.grid?.grid.cells[0][0] == "병합 테스트",
        "grid merge")
      grid.merge(true)
      check(grid.grid?.grid.span(0, 1).across == 1, "grid split")
      grid.cancel.performClick(nil)
      await pause()
      check(current == original && controller.embedRequest == nil, "cancel clears panel")
      NSLog("AppKit shell OK")
    }
  }
#endif
