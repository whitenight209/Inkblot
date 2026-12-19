#if DEBUG
  import SwiftUI
  import AVKit
  import WebKit

  @MainActor enum PublicationProbe {
    static var mounted = Set<InsertKind>()
    static weak var video: Playback?
    static var table = false
    static var checklist = false
    static var cancel = false
    static var alerts = 0
    static func reset() {
      mounted.removeAll()
      video = nil
      table = false
      checklist = false
    }
  }

  extension Workspace {
    @MainActor func respondToStatusAlert(_ alert: NSAlert) {
      PublicationProbe.alerts += 1
      let timer = Timer(timeInterval: 0.18, repeats: false) { _ in
        MainActor.assumeIsolated {
          alert.buttons[PublicationProbe.cancel ? 1 : 0].performClick(nil)
        }
      }
      RunLoop.main.add(timer, forMode: .modalPanel)
    }
    @MainActor func publicationRegression(reopened: Bool) async {
      guard isRegression, let dir = Session.demo else { exit(70) }
      func wait() async { try? await Task.sleep(for: .milliseconds(480)) }
      func check(_ ok: Bool, _ label: String) {
        NSLog("Publication %d %@", ok ? 1 : 0, label)
        if !ok { exit(71) }
      }
      func find<T: NSView>(_ view: NSView, _ kind: T.Type) -> T? {
        if let match = view as? T { return match }
        return view.subviews.compactMap { find($0, kind) }.first
      }
      let draftID: UUID
      let publishedID: UUID
      let attachment = Attachment(
        id: UUID(uuidString: "C96D22D0-E045-48FD-A29B-E55E18B50B77")!, name: "local.bin",
        data: Data([7, 8, 9]))
      if !reopened {
        let movie = dir.appending(path: "publication.mov")
        let address: String
        do {
          try await Fixture.movie(at: movie)
          address = try await ClipStore.store(movie, in: ClipStore.folder)
        } catch {
          NSLog("fixture error %@", String(describing: error))
          exit(72)
        }
        var grid = ComplexGrid()
        _ = grid.merge(.init(row: 0, col: 0, down: 1, across: 2))
        let body = [
          "# 발행 검사", "- [x] 유지", "| A | B |", "| --- | --- |", "| 1 | 2 |",
          "[링크](https://example.com)", Embed(kind: .video, title: "시험 영상", address: address).source,
          Embed(kind: .grid, title: "복합 표", grid: grid).source,
          "[YouTube](https://youtu.be/abcdefghijk)",
        ].joined(separator: "\n")
        create(
          body: [
            "# 별도 게시물", Embed(kind: .grid, title: "복합 표", grid: grid).source,
            "[YouTube](https://youtu.be/abcdefghijk)",
          ].joined(separator: "\n"))
        await wait()
        guard let other = current else { exit(81) }
        mode = .source
        await wait()
        requestTransition(other)
        check(PublicationProbe.alerts == 0 && !editable, "source publishes immediately")
        await wait()
        create(body: "독립 초안")
        await wait()
        guard let d = current else { exit(73) }
        draftID = d.id
        create(body: body, attachments: [attachment])
        await wait()
        guard let n = current, let editor = controller.view as? RichView else { exit(74) }
        publishedID = n.id
        let stale = bodyBinding(n)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.insertText("최신 ", replacementRange: editor.selectedRange())
        requestTransition(n)
        check(PublicationProbe.alerts == 0 && !editable, "no publication confirmation")
        await wait()
        guard let saved = current else { exit(75) }
        check(
          saved.status == .published && saved.body.hasPrefix("# 최신 발행 검사"),
          "publish includes pending input")
        stale.wrappedValue = "금지"
        commitMedia(n.id, file: attachment, insert: true)
        edit(n.id) {
          $0.attachments.removeAll()
          $0.body = "금지"
        }
        perform(.mode)
        format(.bold)
        insertEmbed(.link)
        await wait()
        check(
          current == saved && !store.dirty && !editable && controller.embedRequest == nil,
          "stale edits, attachments and shortcuts blocked")
        PublicationProbe.cancel = true
        requestTransition(saved)
        check(PublicationProbe.alerts == 1 && current == saved && !editable, "cancel keeps published")
        PublicationProbe.cancel = false
        requestTransition(saved)
        check(PublicationProbe.alerts == 2, "resume requires confirmation")
        await wait()
        check(current?.canEdit == true && controller.view is RichView, "resume editing")
        guard let editing = current else { exit(76) }
        requestTransition(editing)
        check(PublicationProbe.alerts == 2 && !editable, "republish immediately")
        await wait()
      } else {
        guard let d = db.notes.first(where: { $0.body.contains("독립 초안") }),
          let p = db.notes.first(where: { $0.body.hasPrefix("# 최신 발행 검사") })
        else { exit(77) }
        draftID = d.id
        publishedID = p.id
      }
      scope = .all
      selection = draftID
      await wait()
      guard let draft = controller.view as? RichView, let win = draft.window,
        let root = win.contentView
      else { exit(78) }
      check(editable && current?.status == .draft && mode == .rich, "independent live draft")
      mode = .source
      await wait()
      PublicationProbe.reset()
      selection = publishedID
      await wait()
      guard let published = current else { exit(79) }
      check(
        published.status == .published && !editable && published.attachments == [attachment]
          && published.body.contains("- [x] 유지"), "published status, checklist and attachment")
      check(
        find(root, RichView.self) == nil && find(root, SourceTextView.self) == nil,
        "no active editor")
      check(
        PublicationProbe.table && PublicationProbe.checklist, "locked table and checklist mounted")
      check(
        PublicationProbe.mounted.contains(.link) && PublicationProbe.mounted.contains(.video),
        "link and player mounted")
      check(find(root, WKWebView.self) == nil, "no web navigation on publish")
      PublicationProbe.video?.playing = true
      await wait()
      guard let player = find(root, AVPlayerView.self)?.player else { exit(80) }
      for _ in 0..<6 where player.currentTime().seconds < 0.1 { await wait() }
      check(player.currentTime().seconds > 0.1, "local movie plays in read-only preview")
      player.pause()
      PublicationProbe.reset()
      selection = db.notes.first { $0.body.hasPrefix("# 별도 게시물") }?.id
      await wait()
      check(
        current?.status == .published && PublicationProbe.mounted.contains(.grid)
          && PublicationProbe.mounted.contains(.youtube) && find(root, WKWebView.self) == nil,
        "second published document renders grid and idle YouTube card")
      selection = draftID
      await wait()
      check(
        mode == .rich && controller.view is RichView && current?.canEdit == true,
        "return from preview opens live editor")
      let disk = try! Library.read(store.url)
      check(
        disk.notes.first { $0.id == publishedID } == published
          && disk.notes.first { $0.id == draftID }?.status == .draft, "disk matches both statuses")
      print("Publication regression OK", reopened ? "new process" : "first process")
    }
  }
#endif
