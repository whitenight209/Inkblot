#if DEBUG
  import AVKit
  import SwiftUI
  import WebKit

  enum Fixture {
    static func movie(at url: URL) async throws {
      let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
      let input = AVAssetWriterInput(
        mediaType: .video,
        outputSettings: [
          AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180,
        ])
      let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
          kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180,
        ])
      writer.add(input)
      guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
      writer.startSession(atSourceTime: .zero)
      for i in 0..<72 {
        for _ in 0..<500 where !input.isReadyForMoreMediaData {
          try await Task.sleep(for: .milliseconds(5))
        }
        var pb: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool,
          CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) == 0, let pb
        else { throw CocoaError(.fileWriteUnknown) }
        CVPixelBufferLockBaseAddress(pb, [])
        let address = CVPixelBufferGetBaseAddress(pb)!
        for row in 0..<180 {
          let line = address.advanced(by: row * CVPixelBufferGetBytesPerRow(pb))
            .assumingMemoryBound(to: UInt32.self)
          for col in 0..<320 { line[col] = abs(col - 4 * i) < 16 ? 0xfff6_b723 : 0xff18_2436 }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        guard adaptor.append(pb, withPresentationTime: CMTime(value: Int64(i), timescale: 24))
        else { throw CocoaError(.fileWriteUnknown) }
      }
      input.markAsFinished()
      await writer.finishWriting()
      if let error = writer.error { throw error }
    }
  }
  extension Workspace {
    @MainActor func liveRegression(reopened: Bool) async {
      guard isRegression, let root = Session.demo else { exit(50) }
      func wait() async { try? await Task.sleep(for: .milliseconds(500)) }
      func check(_ ok: Bool, _ label: String) {
        NSLog("Live %d %@", ok ? 1 : 0, label)
        if !ok { exit(51) }
      }
      mode = .rich
      if reopened {
        selection = db.notes.first { $0.body.contains("## Heading test") }?.id
      } else {
        create()
      }
      await wait()
      guard let v = controller.view as? RichView, let win = v.window else { exit(52) }
      win.makeFirstResponder(v)
      func type(_ s: String) {
        for ch in s { v.insertText(String(ch), replacementRange: v.selectedRange()) }
      }
      let sample = "### 붙여넣기 👨‍👩‍👧‍👦\n###### 마지막\n"
      if !reopened {
        type("## ")
        check(
          v.string.isEmpty && v.document.source == "## " && v.selectedRange().location == 0,
          "instant empty heading")
        v.undo(nil)
        check(v.string == "##", "undo delimiter")
        v.redo(nil)
        type("Heading test")
        v.insertNewline(nil)
        type("#### ")
        let un = NSRange(location: NSNotFound, length: 0)
        for part in ["ㅎ", "하", "한"] {
          v.setMarkedText(
            part, selectedRange: NSRange(location: 1, length: 0), replacementRange: un)
        }
        check(
          v.hasMarkedText() && current?.body.hasSuffix("#### ") == true,
          "heading composition before commit")
        v.insertText("한", replacementRange: un)
        v.insertNewline(nil)
        let board = NSPasteboard.withUniqueName()
        board.setString(sample, forType: .string)
        let pasted = v.pastePlain(board)
        board.releaseGlobally()
        check(pasted && v.string == "Heading test\n한\n붙여넣기 👨‍👩‍👧‍👦\n마지막\n", "private pasteboard")
        type("/h5")
        check(v.floating != nil && v.commandList.count == 1, "slash filter")
        v.runCommand(0)
        type("편집")
        check(v.document.source.hasSuffix("##### 편집"), "slash heading")
        v.setSelectedRange((v.string as NSString).range(of: "편집"))
        v.showSelectionTools()
        check(v.floating != nil, "selection bar")
        v.setSelectedRange(NSRange(location: v.string.utf16.count, length: 0))
        v.insertNewline(nil)
        let external = root.appending(path: "input.mov")
        let address: String
        do {
          try await Fixture.movie(at: external)
          address = try await ClipStore.store(external, in: ClipStore.folder)
          try FileManager.default.moveItem(at: external, to: root.appending(path: "moved.mov"))
        } catch {
          NSLog("Video test %@", String(describing: error))
          exit(53)
        }
        var grid = ComplexGrid()
        grid.cells[1][1] = "병합 유지"
        _ = grid.merge(.init(row: 0, col: 0, down: 2, across: 2))
        let items: [Embed] = [
          .init(kind: .link, title: "웹", address: "https://example.com"),
          .init(kind: .grid, title: "복합 표", grid: grid),
          .init(kind: .youtube, title: "YouTube", address: "https://youtu.be/abcdefghijk"),
          .init(kind: .video, title: "로컬 영상", address: address),
        ]
        for item in items {
          type("/" + String(describing: item.kind))
          check(v.commandList.first?.kind == item.kind, "media slash " + item.kind.rawValue)
          v.runCommand(0)
          await wait()
          guard let request = controller.embedRequest, win.attachedSheet != nil else { exit(54) }
          controller.embedRequest = nil
          request.save(item)
          await wait()
        }
        type("계속 입력")
        await wait()
        for item in items {
          let index = v.document.rows.firstIndex { $0.embed?.kind == item.kind }!
          var updated = item
          if item.kind == .grid { updated.grid?.cells[2][2] = "수정" } else { updated.title += " 수정" }
          SlashFixture.next = (updated, nil)
          v.editBlock(index, item: item)
          await wait()
          for _ in 0..<10 where controller.embedRequest != nil { await wait() }
          await wait()
          check(v.document.rows[index].embed == updated, "edited " + item.kind.rawValue)
        }
        for _ in 0..<8 where store.dirty { await wait() }
        check(
          !store.dirty && current?.body.hasSuffix("계속 입력") == true,
          "continue below embeds and autosave")
      }
      let raw = v.document.source
      check(
        raw.hasPrefix("## Heading test\n#### 한\n" + sample + "##### 편집\n"),
        "stored heading Markdown")
      check(
        v.cards.count == 4
          && v.cards.values.allSatisfy {
            $0.window === win && $0.frame.width > 100 && $0.frame.height > 40
          }, "four live card frames")
      let items = v.document.rows.compactMap(\.embed)
      check(
        items.allSatisfy {
          $0.kind == .grid ? $0.grid?.cells[2][2] == "수정" : $0.title.hasSuffix(" 수정")
        }, "edited values")
      check(
        items[1].grid?.spans.count == 1 && items[1].grid?.cells[1][1] == "병합 유지",
        "complex table intact")
      check(
        NSWorkspace.shared.urlForApplication(toOpen: URL(string: items[0].address)!) != nil,
        "link has browser handler (not opened)")
      check(
        items[2].playerRequest?.url?.host == "www.youtube-nocookie.com",
        "YouTube player configured offline")
      guard let host = v.cards.values.first(where: { $0.rootView.item.kind == .video }) else {
        exit(55)
      }
      func find<T: NSView>(_ node: NSView, _ type: T.Type) -> T? {
        if let match = node as? T { return match }
        return node.subviews.compactMap { find($0, type) }.first
      }
      check(find(v, WKWebView.self) == nil, "no automatic YouTube navigation")
      v.scrollToVisible(host.frame)
      v.layoutSubtreeIfNeeded()
      let target = v.hitTest(
        v.convert(NSPoint(x: host.frame.midX, y: host.frame.midY), to: v.superview))
      check(target === host || target?.isDescendant(of: host) == true, "player receives clicks")
      host.rootView.playback.playing = true
      await wait()
      guard let player = find(host, AVPlayerView.self)?.player else { exit(56) }
      for _ in 0..<6 where player.currentTime().seconds < 0.15 { await wait() }
      check(
        player.currentItem?.status == .readyToPlay && player.currentTime().seconds > 0.1,
        "AVPlayerView time advanced")
      player.pause()
      if !reopened {
        for m in [Mode.source, .split, .preview, .rich] {
          mode = m
          await wait()
          check(current?.body == raw, "media roundtrip " + m.rawValue)
        }
      }
      print("Live editor and media", reopened ? "fresh process" : "created", "OK")
    }
  }
#endif
