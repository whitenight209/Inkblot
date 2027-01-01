#if DEBUG
import AppKit

extension Workspace {
  private static let taskFixture = "# 할 일 노트\n\n저장된 본문입니다\n- [ ] 계획\n  - [x] 준비\n    - [ ] 세부 사항\n마지막 문장"

  // Check ink inside the text area, excluding both the caret and the checkbox gutter.
  func checkTaskDisplay(_ name: String) {
    guard isRegression, let dir = Session.demo, let view = controller.view as? TreeTextView,
      current?.body == Self.taskFixture, view.string == current?.document.plain,
      view.visibleRect.minY < 2 else { exit(230) }
    let area = view.visibleRect.intersection(NSRect(x: 0, y: 0, width: 420, height: 280))
    guard let rep = view.bitmapImageRepForCachingDisplay(in: area) else { exit(231) }
    view.cacheDisplay(in: area, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: name + ".png"))
    for text in ["저장된 본문입니다", "세부 사항", "마지막 문장"] {
      let range = (view.string as NSString).range(of: text)
      let rect = view.convert(window.convertFromScreen(view.firstRect(forCharacterRange: range, actualRange: nil)), from: nil)
      guard view.visibleRect.intersects(rect), rect.width > 12,
        let sample = view.bitmapImageRepForCachingDisplay(in: rect) else { exit(232) }
      view.cacheDisplay(in: rect, to: sample)
      var low: CGFloat = 1, high: CGFloat = 0
      for y in stride(from: 0, to: sample.pixelsHigh, by: 2) {
        for x in stride(from: 6, to: sample.pixelsWide, by: 2) {
          guard let c = sample.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
          low = min(low, c.greenComponent)
          high = max(high, c.greenComponent)
        }
      }
      guard high - low > 0.18 else { NSLog("Missing glyphs %@", text); exit(233) }
      NSLog("AppKit 1 %@ visible %@", name, text)
    }
  }

  func taskDepthRegression() async {
    guard isRegression else { exit(234) }
    func pause() async { try? await Task.sleep(for: .milliseconds(275)) }
    func check(_ ok: Bool, _ message: String) {
      NSLog("AppKit %d %@", ok ? 1 : 0, message)
      if !ok { exit(235) }
    }
    let long = "긴 문서 시작\n" + String(repeating: "본문입니다\n", count: 120) + "- [ ] 끝"
    create(body: long)
    await pause()
    let longID = selection
    create(body: "# 할 일 노트\n\n저장된 본문입니다\n- [ ] 계획\n- [x] 준비\n- [ ] 세부 사항\n마지막 문장")
    await pause()
    guard let view = controller.view as? TreeTextView, let note = current else { exit(236) }
    window.makeFirstResponder(view)
    func cursor(_ text: String) {
      view.setSelectedRange(NSRange(location: (view.string as NSString).range(of: text).location, length: 0))
    }
    func tab(_ back: Bool = false) {
      let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: back ? [.shift] : [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!
      view.keyDown(with: event)
    }
    cursor("계획")
    tab()
    check(current == note, "no indent without a parent")
    cursor("준비")
    tab()
    cursor("세부 사항")
    tab()
    tab()
    check(current?.body == Self.taskFixture, "two levels and independent check states")
    func checkTaskCursor(_ title: String) {
      let range = (view.string as NSString).range(of: title)
      let text = window.convertFromScreen(view.firstRect(forCharacterRange: range, actualRange: nil))
      let point = NSPoint(x: text.minX - 19, y: text.midY)
      let local = view.convert(point, from: nil)
      let label = view.convert(NSPoint(x: text.minX + 1, y: text.midY), from: nil)
      check(view.taskTarget(at: local)?.start == UInt32(range.location) && view.taskTarget(at: label) == nil,
        "checkbox target excludes text " + title)
      let previous = NSCursor.current
      defer { previous.set() }
      func mouse(_ type: NSEvent.EventType) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
      }
      NSCursor.iBeam.set()
      view.cursorUpdate(with: mouse(.mouseMoved))
      check(NSCursor.current == .pointingHand, "pointing hand " + title)
      let before = view.taskTarget(at: local)?.value
      view.mouseDown(with: mouse(.leftMouseDown))
      check(view.taskTarget(at: local)?.value == (before == "☑" ? "☐" : "☑"), "click same target " + title)
      view.undo(nil)
      view.isEditable = false
      check(view.taskTarget(at: local) == nil, "no read-only checkbox target " + title)
      view.isEditable = true
    }
    for title in ["계획", "준비", "세부 사항"] { checkTaskCursor(title) }
    cursor("세부 사항")
    let menu = NSMenu()
    check(view.taskCommands(menu) && menu.items.count == 2 && menu.items[1].isEnabled, "task context menu")
    cursor("준비")
    tab(true)
    check(current?.body.contains("- [x] 준비\n  - [ ] 세부 사항") == true, "shift tab moves subtree")
    view.undo(nil)
    check(current?.body == Self.taskFixture, "undo subtree")
    cursor("세부 사항")
    view.deleteBackward(nil)
    check(current?.body.contains("\n  - [ ] 세부 사항") == true, "backspace outdent")
    view.undo(nil)
    cursor("세부 사항")
    view.setSelectedRange(NSRange(location: view.selectedRange().location + "세부 사항".utf16.count, length: 0))
    view.insertNewline(nil)
    check(current?.body.contains("세부 사항\n    - [ ] \n마지막") == true, "return at same level")
    view.insertNewline(nil)
    check(current?.body.contains("세부 사항\n  - [ ] \n마지막") == true, "return in empty task")
    view.undo(nil)
    view.undo(nil)
    check(current?.body == Self.taskFixture, "restore nested tasks")
    store.editContent(note.id) { $0.pinned = true }
    for other in db.notes.filter({ $0.id != note.id && $0.pinned }) { store.editContent(other.id) { $0.pinned = false } }
    selection = longID
    await pause()
    guard let longView = controller.view as? TreeTextView else { exit(237) }
    check(current?.body == long && longView.visibleRect.minY < 2 && longView.string.hasPrefix("긴 문서 시작"),
      "open long document at top")
    selection = note.id
    await pause()
    checkTaskDisplay("todo-selected")
    let folder = Folder(name: "잠금 표시 검사")
    store.db.folders.append(folder)
    let lockedNote = Note(folder: folder.id, body: Self.taskFixture)
    store.db.notes.append(lockedNote)
    let password = "temporary test"
    check(locks.lock(folder.id, password: password) && locks.enter(folder.id, in: db, password: password),
      "unlock temporary task folder")
    sidebarSelection.wrappedValue = .folder(folder.id)
    await pause()
    checkTaskDisplay("todo-unlocked")
    sidebarSelection.wrappedValue = .all
    await pause()
    check(closed(folder.id) && current?.id == note.id, "leaving folder relocks")
  }
}
#endif
