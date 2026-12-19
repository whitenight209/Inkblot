#if DEBUG
  import SwiftUI
  @MainActor enum SlashFixture {
    static var next: (Embed, URL?)?
  }
  extension Workspace {
    @MainActor func slashRegression(reopened: Bool) async {
      guard isRegression, let root = Session.demo else { exit(91) }
      func wait(_ ms: Int = 450) async { try? await Task.sleep(for: .milliseconds(ms)) }
      func check(_ ok: Bool, _ label: String) {
        NSLog("Slash %d %@", ok ? 1 : 0, label)
        if !ok { exit(92) }
      }
      let kinds = InsertKind.allCases.filter(\.extra)
      let header = "# 슬래시 검사"
      scope = .all
      if reopened {
        selection = db.notes.first { $0.body.hasPrefix(header) }?.id
      } else {
        create(body: header + "\n**본문**\n")
      }
      await wait()
      guard let v = controller.view as? RichView, let win = v.window else { exit(93) }
      func key(_ code: UInt16) {
        let e = NSEvent.keyEvent(
          with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
          windowNumber: win.windowNumber, context: nil, characters: "",
          charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        v.keyDown(with: e)
      }
      func type(_ s: String) {
        for ch in s { v.insertText(String(ch), replacementRange: v.selectedRange()) }
      }
      func end() {
        win.makeFirstResponder(v)
        v.setSelectedRange(NSRange(location: v.document.length, length: 0))
      }
      func sheet(_ kind: InsertKind) async {
        check(controller.embedRequest?.item.kind == kind, "sheet " + kind.rawValue)
        await wait(250)
        check(win.attachedSheet != nil, "attached")
        for _ in 0..<30 where controller.embedRequest != nil { await wait(100) }
        await wait(350)
        check(controller.embedRequest == nil && SlashFixture.next == nil, "submitted")
      }
      if !reopened {
        end()
        for command in EditorCommand.all where command.marker != nil {
          let original = v.document.source
          type("/" + String(command.search.split(separator: " ").first!))
          check(v.commandList.first?.marker == command.marker, "legacy " + command.title)
          let table = v.openTable
          var opened = false
          v.openTable = { _ in opened = true }
          key(36)
          v.openTable = table
          check(
            command.marker == "table" ? opened : v.document.source.hasSuffix(command.marker!),
            "applied")
          v.commit(original, NSRange(location: RichDocument(original).length, length: 0))
        }
        type("/")
        key(126)
        check(v.highlighted == v.commandList.count - 1 && v.highlighted > 10, "wrap")
        key(125)
        check(v.highlighted == 0, "down")
        key(53)
        check(v.floating == nil && v.document.source.hasSuffix("/"), "escape")
        let un = NSRange(location: NSNotFound, length: 0)
        v.setMarkedText("ㅋ", selectedRange: NSRange(location: 1, length: 0), replacementRange: un)
        check(v.hasMarkedText() && v.commandList.isEmpty, "IME")
        v.insertText("코드", replacementRange: un)
        check(v.commandList.first?.kind == .code, "Korean")
        key(53)
        v.setSelectedRange(NSRange(location: v.document.length - 3, length: 3))
        type("/turn")
        key(36)
        key(125)
        key(125)
        key(48)
        check(v.document.source.hasSuffix("## **본문**\n"), "turn")
        type("/duplicate")
        key(36)
        check(v.document.source.hasSuffix("## **본문**\n## **본문**\n"), "duplicate")
        v.undo(nil)
        check(v.document.source.hasSuffix("/duplicate"), "undo")
        v.redo(nil)
        let target = db.notes.first { $0.id != selection && $0.deleted == nil }!
        for kind in kinds {
          end()
          var fixture = Embed.starter(kind)
          var picked: URL?
          switch kind {
          case .file, .image:
            let url = root.appending(path: kind == .image ? "sample.tiff" : "file.txt")
            let bytes =
              kind == .image
              ? NSImage(systemSymbolName: "heart", accessibilityDescription: nil)!
                .tiffRepresentation! : Data("hello".utf8)
            try! bytes.write(to: url)
            fixture.title = url.lastPathComponent
            fixture.option = fixture.title
            picked = url
          case .code:
            fixture.option = "python"
            fixture.detail = "print('한글 👋')\n```"
          case .page:
            fixture.title = target.title
            fixture.address = target.id.uuidString
          case .callout, .decision, .toggle: fixture.detail = "**내용**\n보존"
          default: break
          }
          let direct = kind == .divider || kind == .toc
          if !direct { SlashFixture.next = (fixture, picked) }
          type("/" + String(describing: kind))
          check(v.floating != nil && v.commandList.first?.kind == kind, "command " + kind.rawValue)
          key(36)
          if !direct { await sheet(kind) }
          if let picked { try! FileManager.default.removeItem(at: picked) }
          check(v.document.rows.compactMap(\.embed).last?.kind == kind, "inserted " + kind.rawValue)
        }
        for kind in kinds where kind != .code {
          let i = v.document.rows.firstIndex { $0.embed?.kind == kind }!
          let old = v.document.rows[i].embed!
          let before = v.document.source
          var changed = old
          if kind == .toc || kind == .divider {
            v.editBlock(i, item: old)
            await wait()
            guard let req = controller.embedRequest, win.attachedSheet != nil else { exit(95) }
            controller.embedRequest = nil
            req.save(nil)
            await wait()
            check(!v.document.rows.contains { $0.embed?.kind == kind }, "remove " + kind.rawValue)
            v.undo(nil)
            check(v.document.source == before, "restore " + kind.rawValue)
            continue
          }
          switch kind {
          case .page:
            let next = db.notes.first {
              $0.id != target.id && $0.id != selection && $0.deleted == nil
            }!
            changed.title = next.title
            changed.address = next.id.uuidString
          case .diagram: changed.detail = "flowchart LR\n시작 -->|네| 완료"
          case .math: changed.detail = #"\frac{a_1}{\sqrt{b}}"#
          case .date: changed.option = "2032-02-29"
          case .status: changed.option = "완료"
          case .decision: changed.option = "채택"
          case .callout: changed.option = "주의"
          case .toggle: changed.detail = "펼치기 **수정**"
          default: changed.title += " 수정"
          }
          SlashFixture.next = (changed, nil)
          v.editBlock(i, item: old)
          await sheet(kind)
          check(v.document.rows[i].embed == changed, "updated " + kind.rawValue)
        }
        let index = v.document.rows.firstIndex { $0.embed?.kind == .code }!
        let old = v.document.rows[index].embed!
        var new = old
        new.option = "swift"
        SlashFixture.next = (new, nil)
        v.editBlock(index, item: old)
        await sheet(.code)
        check(v.document.rows[index].embed == new, "edited")
        await wait(600)
        check(!store.dirty, "autosave")
        try! Data(v.document.source.utf8).write(to: root.appending(path: "edited-blocks.md"))
      }
      check(
        (try? Data(contentsOf: root.appending(path: "edited-blocks.md")))
          == Data(v.document.source.utf8), "edited source bytes")
      let items = v.document.rows.compactMap(\.embed)
      check(items.map(\.kind) == kinds && v.cards.count == kinds.count, "all cards")
      check(
        v.cards.values.allSatisfy {
          $0.window === win && $0.frame.width > 100 && $0.frame.height > 25
        }, "card frames")
      let board = NSPasteboard.withUniqueName()
      check(
        items[0].copyCode(to: board) && board.string(forType: .string) == "print('한글 👋')\n```"
          && items[0].option == "swift", "copy")
      board.releaseGlobally()
      for item in items where [.image, .file].contains(item.kind) {
        guard let url = AssetLibrary.resolve(item.address) else { exit(94) }
        check(
          item.kind == .image
            ? NSImage(contentsOf: url) != nil : (try? Data(contentsOf: url)) == Data("hello".utf8),
          "asset after original removed")
      }
      let toc = v.cards.values.first { $0.rootView.item.kind == .toc }!.rootView
      check(toc.outline.count == 3, "toc")
      toc.jump?(0)
      check(v.selectedRange().location == 0, "jump")
      let source = v.document.source
      let id = selection
      post(UUID(uuidString: items.last!.address)!)
      await wait()
      check(selection != id, "internal link")
      selection = id
      await wait()
      check(current?.body == source, "return")
      if !reopened {
        for item in items {
          create(body: "# locked-" + String(describing: item.kind) + "\n" + item.source)
          let n = current!
          try! store.transition(n.id, from: .draft)
        }
        await wait()
      }
      for item in items {
        PublicationProbe.reset()
        let name = "# locked-" + String(describing: item.kind) + "\n"
        selection = db.notes.first { $0.body.hasPrefix(name) }?.id
        await wait(230)
        insertEmbed(item.kind)
        check(
          PublicationProbe.mounted.contains(item.kind) && current?.status == .published && !editable
            && controller.embedRequest == nil && current?.body == name + item.source,
          "locked " + item.kind.rawValue)
      }
      print("Slash regression OK", reopened ? "new process" : "first process")
    }
  }
#endif
