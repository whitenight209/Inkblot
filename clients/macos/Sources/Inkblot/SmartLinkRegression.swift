#if DEBUG
import AppKit
import WebKit

extension Workspace {
  func smartLinkRegression(reopened: Bool) async {
    guard isRegression, let dir = Session.demo else { exit(240) }
    let live = CommandLine.arguments.contains("--links-live")
    var ok = true
    func check(_ condition: Bool, _ name: String) {
      NSLog("SmartLink %d %@", condition ? 1 : 0, name)
      if !condition { ok = false }
    }
    func pause() async { try? await Task.sleep(for: .milliseconds(240)) }
    func note(_ body: String) async -> TreeTextView {
      create(body: body)
      await pause()
      guard let editor = controller.view as? TreeTextView else { exit(241) }
      window.makeFirstResponder(editor)
      editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
      return editor
    }
    func capture(_ editor: TreeTextView, _ name: String) {
      editor.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
      let area = editor.visibleRect.intersection(NSRect(x: 0, y: 0, width: 700, height: 460))
      guard !area.isEmpty, let rep = editor.bitmapImageRepForCachingDisplay(in: area) else { exit(242) }
      editor.cacheDisplay(in: area, to: rep)
      try? rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: name + ".png"))
    }
    if reopened {
      selection = db.notes.first(where: { $0.title == "링크 미리보기" })?.id
      await pause()
      guard let view = controller.view as? TreeTextView, view.webLinks.map(\.display) == [.card, .inline, .card],
        view.webLinks.last?.youtube == true, view.linkPlayer == nil else { exit(243) }
      capture(view, "links-reopened")
      NSLog("SmartLink 1 reload, no automatic playback")
      return
    }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let issue = "https://example.org/guide"
    let website = live ? "https://www.apple.com/mac/" : issue
    let video = "https://www.youtube.com/watch?v=M7lc1UVf-VE"
    let icon = NSImage(systemSymbolName: "book", accessibilityDescription: nil)
    LinkPreview(title: "편집기 사용 안내", image: nil, icon: icon?.tiffRepresentation).save(URL(string: issue)!)
    if !live { LinkPreview(title: "YouTube 동영상").save(URL(string: video)!) }
    func paste(_ view: TreeTextView, _ value: String) {
      board.clearContents()
      board.setString(value, forType: .string)
      check(view.readSelection(from: board, type: .string), "paste")
    }
    let code = await note("\u{60}\u{60}\u{60}swift\nlet url = \n\u{60}\u{60}\u{60}")
    paste(code, issue)
    check(code.webLinks.isEmpty && code.string == "let url = " + issue, "code remains literal")
    let plain = await note("일반 문장 ")
    paste(plain, issue + " 설명")
    check(plain.webLinks.isEmpty && plain.string.hasSuffix(" 설명"), "mixed text remains literal")
    let grid = await note("| A | B |\n| --- | --- |\n| C | D |")
    paste(grid, issue)
    check(grid.webLinks.first?.display == .inline && grid.linkBar?.modes.isEnabled(forSegment: 2) == false, "inline in table")
    let view = await note("# 링크 미리보기\n\n")
    paste(view, website)
    check(view.linkBar?.link.display == .card, "blank paragraph card")
    view.undo(nil)
    check(view.string.hasSuffix(website) && view.webLinks.first?.display == .url, "undo automatic preview")
    view.redo(nil)
    guard let card = view.webLinks.first else { exit(244) }
    func click(_ link: EditorLink, fraction: CGFloat) {
      let box = view.linkRect(link)
      let pt = NSPoint(x: box.minX + box.width * fraction, y: box.midY)
      guard view.webLink(at: pt) == link else { check(false, "hit target \(box)"); return }
      let event = NSEvent.mouseEvent(with: .leftMouseDown, location: view.convert(pt, to: nil), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
      view.mouseDown(with: event)
    }
    click(card, fraction: 0.65)
    check(view.linkBar?.link == card, "select card")
    func change(_ mode: LinkDisplay) {
      guard let control = view.linkBar?.modes else { check(false, "missing link controls"); return }
      control.selectedSegment = LinkDisplay.allCases.firstIndex(of: mode)!
      _ = control.sendAction(control.action, to: control.target)
      check(view.webLinks.first?.display == mode, "mode " + mode.rawValue)
    }
    change(.inline)
    change(.url)
    check(view.string.hasSuffix(website), "exact URL")
    change(.card)
    view.handleLink(.remove, card)
    check(view.webLinks.isEmpty && view.string == "링크 미리보기\n\n", "delete preserves paragraphs")
    view.undo(nil)
    if live { view.handleLink(.refresh, card) }
    view.setSelectedRange(NSRange(location: card.range.location, length: 1))
    board.clearContents()
    board.declareTypes([.string], owner: nil)
    check(view.writeSelection(to: board, type: .string) && board.string(forType: .string) == website, "copy URL")
    view.setSelectedRange(NSRange(location: NSMaxRange(card.range), length: 0))
    view.insertNewline(nil)
    view.insertText("참고 자료  ", replacementRange: view.selectedRange())
    paste(view, issue)
    view.insertText("  확인", replacementRange: view.selectedRange())
    view.insertNewline(nil)
    paste(view, video)
    await pause()
    check(view.webLinks.map(\.display) == [.card,.inline,.card], "card and inline coexist")
    check(view.linkPlayer == nil && view.webLinks.last?.youtube == true, "YouTube idle")
    guard let youtube = view.webLinks.last, view.webLinks.count == 3 else { exit(245) }
    let inline = view.webLinks[1]
    func cell(_ link: EditorLink) -> LinkAttachment? {
      (view.textStorage?.attribute(.attachment, at: link.range.location, effectiveRange: nil) as? NSTextAttachment)?
        .attachmentCell as? LinkAttachment
    }
    check(cell(inline)?.titleText == "편집기 사용 안내", "cached title")
    check(view.linkRect(card).height >= 90 && view.linkRect(inline).height < 45, "attachment height")
    check(view.linkRect(inline).maxY <= view.linkRect(youtube).minY + 1, "separate rows")
    capture(view, "links-toolbar")
    if live {
      click(youtube, fraction: 0.1)
      check(view.linkPlayer?.popover.isShown == true, "open YouTube player")
      if let web = view.linkPlayer?.web {
        check(web.frame.width >= 200 && web.frame.height >= 200, "player size")
        check(!web.configuration.websiteDataStore.isPersistent, "ephemeral WebKit")
        var first: Double?
        var advanced = false
        for _ in 0..<32 {
          try? await Task.sleep(for: .milliseconds(500))
          let result = try? await web.evaluateJavaScript("""
            (()=>{const v=document.querySelector('video'); if(!v)return -1;v.muted=true;
            return v.readyState>=2 && !v.paused && v.videoWidth>0 ? v.currentTime : -2})()
            """) as? Double
          if let t = result, t >= 0 {
            if let first, t > first + 1.5 { advanced = true; break }
            if first == nil { first = t }
          }
        }
        NSLog("YouTube playback advanced %d", advanced ? 1 : 0)
        if !advanced {
          let reason = try? await web.evaluateJavaScript("document.body.innerText.substring(0,200)")
          NSLog("YouTube player status %@", String(describing: reason))
        }
        view.linkPlayer?.stop()
        await pause()
        check(view.linkPlayer == nil, "close player")
      }
      for link in [card, youtube] {
        NSLog("LinkPresentation %@ title %@ thumbnail %d",link.domain,cell(link)?.titleText ?? "",cell(link)?.hasThumbnail == true ? 1 : 0)
      }
    }
    click(inline, fraction: 0.5)
    check(view.linkBar?.link == inline, "select inline")
    capture(view, "links-ready")
    if let n = current { requestTransition(n) }
    await pause()
    guard let published = controller.view as? TreeTextView, let savedLink = published.webLinks.first else { exit(246) }
    check(!published.isEditable, "published read only")
    let doc = published.document
    published.handleLink(.remove, savedLink)
    check(published.document == doc, "read only delete rejected")
    if !ok { exit(247) }
  }
}
#endif
