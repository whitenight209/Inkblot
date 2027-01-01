import AppKit
import Combine

@MainActor final class ClickButton: NSButton {
  var handler: () -> Void
  init(_ title: String, icon: String? = nil, _ handler: @escaping () -> Void) {
    self.handler = handler
    super.init(frame: .zero)
    self.title = title
    bezelStyle = .rounded
    if let icon {
      image = NSImage(systemSymbolName: icon, accessibilityDescription: title)
      imagePosition = .imageOnly
      toolTip = title
      setAccessibilityLabel(title)
      bezelStyle = .texturedRounded
    }
    target = self
    action = #selector(clicked)
    sizeToFit()
  }
  required init?(coder: NSCoder) { nil }
  @objc func clicked() { handler() }
}

extension NSScrollView {
  func useSmallScrollers() {
    verticalScroller?.controlSize = .small
    horizontalScroller?.controlSize = .small
  }
}

extension NSView {
  func fill(_ child: NSView, inset: CGFloat = 0) {
    addSubview(child)
    child.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      child.topAnchor.constraint(equalTo: topAnchor, constant: inset),
      child.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
      child.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
      child.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
    ])
  }
}
extension NSMenu {
  @discardableResult func command(
    _ name: String, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command,
    enabled: Bool = true, _ run: @escaping () -> Void
  ) -> NSMenuItem {
    let item = NoteMenuItem(name, run)
    item.keyEquivalent = key
    item.keyEquivalentModifierMask = modifiers
    item.isEnabled = enabled
    addItem(item)
    return item
  }
  func branch(_ name: String) -> NSMenu {
    let child = NSMenu(title: name)
    let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
    item.submenu = child
    addItem(item)
    return child
  }
}
extension Delegate: NSMenuDelegate {
  func installMenus() {
    let bar = NSMenu()
    let app = bar.branch("Inkblot")
    app.autoenablesItems = false
    app.delegate = self
    app.addItem(
      withTitle: "Inkblot에 관하여", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
      keyEquivalent: "")
    app.addItem(.separator())
    app.command("설정…", ",", enabled: Session.demo == nil) { [weak self] in
      self?.workspace?.showSettings()
    }
    app.addItem(.separator())
    app.command("업데이트 확인…") { Updates.shared.check(manual: true) }.tag = 41
    app.command("자동 다운로드 및 종료 시 설치") { Updates.shared.automatic.toggle() }.tag = 42
    app.addItem(.separator())
    let services = app.branch("서비스")
    NSApp.servicesMenu = services
    app.addItem(
      withTitle: "Inkblot 가리기", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    app.addItem(
      withTitle: "기타 가리기", action: #selector(NSApplication.hideOtherApplications(_:)),
      keyEquivalent: "h"
    ).keyEquivalentModifierMask = [.option, .command]
    app.addItem(
      withTitle: "모두 보기", action: #selector(NSApplication.unhideAllApplications(_:)),
      keyEquivalent: "")
    app.addItem(.separator())
    app.addItem(
      withTitle: "Inkblot 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    let file = bar.branch("파일")
    file.delegate = self
    for action in Action.file {
      if [.duplicate, .attach, .export, .save].contains(action) { file.addItem(.separator()) }
      let key: [Action: String] = [.new: "n", .smart: "n", .duplicate: "d", .save: "s"]
      file.command(
        action.rawValue, key[action] ?? "", action == .smart ? [.shift, .command] : .command
      ) { post(action) }
    }
    file.addItem(.separator())
    file.addItem(withTitle: "닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    let edit = bar.branch("편집")
    for (name, selector, key) in [
      ("실행 취소", "undo:", "z"), ("다시 실행", "redo:", "Z"), ("오리기", "cut:", "x"), ("복사", "copy:", "c"),
      ("붙여넣기", "paste:", "v"), ("삭제", "delete:", ""), ("전체 선택", "selectAll:", "a"),
    ] {
      if key == "x" { edit.addItem(.separator()) }
      edit.addItem(withTitle: name, action: Selector(selector), keyEquivalent: key)
    }
    edit.addItem(.separator())
    edit.command("검색", "f", [.command, .option]) { post(Action.search) }
    let find = edit.addItem(
      withTitle: "메모에서 찾기", action: #selector(NSTextView.performTextFinderAction(_:)),
      keyEquivalent: "f")
    find.tag = NSTextFinder.Action.showFindInterface.rawValue
    let format = bar.branch("포맷")
    format.delegate = self
    for group in Style.groups {
      if !format.items.isEmpty { format.addItem(.separator()) }
      for style in group {
        if style == .code {
          format.command(style.rawValue, "c", [.command, .shift]) { post(style) }
          format.command("코드 블록", "c", [.command, .option, .shift]) { [weak self] in
            (self?.workspace?.controller.view as? TreeTextView)?.run("codeBlock")
          }
          continue
        }
        let keys: [Style: String] = [
          .bold: "b", .italic: "i", .underline: "u", .task: "l", .table: "t",
        ]
        format.command(
          style.rawValue, keys[style] ?? "",
          style == .table ? [.command, .option] : style == .task ? [.command, .shift] : .command
        ) { post(style) }
      }
    }
    let insert = bar.branch("삽입")
    insert.delegate = self
    let view = bar.branch("보기")
    view.delegate = self
    view.command("사이드바 전환", "s", [.command, .control]) { [weak self] in
      self?.workspace?.shell.toggleSidebar(nil)
    }
    view.command("목록", "1") { [weak self] in self?.workspace?.gallery = false }.tag = 51
    view.command("갤러리", "2") { [weak self] in self?.workspace?.gallery = true }.tag = 52
    view.addItem(.separator())
    view.command("도구 막대 사용자화…") { [weak self] in
      self?.workspace?.shell.toolbar.runCustomizationPalette(nil)
    }
    view.addItem(.separator())
    view.addItem(
      withTitle: "전체 화면 전환", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f"
    ).keyEquivalentModifierMask = [.control, .command]
    let windows = bar.branch("윈도우")
    windows.addItem(
      withTitle: "최소화", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    windows.addItem(
      withTitle: "확대/축소", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
    NSApp.windowsMenu = windows
    NSApp.mainMenu = bar
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    if menu.title == "삽입" {
      menu.removeAllItems()
      guard let w = workspace else { return }
      w.shell.populateInsert(menu)
      menu.autoenablesItems = false
      if !w.editable || !w.window.isKeyWindow || w.window.attachedSheet != nil {
        for item in menu.items { item.isEnabled = false }
      }
      return
    }
    if let check = menu.item(withTag: 41), let automatic = menu.item(withTag: 42) {
      let updates = Updates.shared
      check.title = updates.busy ? "업데이트 확인 중…" : updates.status
      automatic.state = updates.automatic ? .on : .off
      check.isEnabled =
        !updates.busy && Session.demo == nil && workspace?.window.attachedSheet == nil
      automatic.isEnabled = check.isEnabled
    } else {
      menu.autoenablesItems = false
      let active = workspace?.window.isKeyWindow == true && workspace?.window.attachedSheet == nil
      let note = workspace?.current
      for item in menu.items where item is NoteMenuItem {
        item.isEnabled = active
        if menu.title == "포맷" { item.isEnabled = active && workspace?.editable == true }
        if menu.title == "파일", let action = Action(rawValue: item.title) {
          switch action {
          case .attach: item.isEnabled = active && workspace?.editable == true
          case .pin, .duplicate: item.isEnabled = active && note != nil && note?.deleted == nil
          case .html, .portable, .export: item.isEnabled = active && note != nil
          default: break
          }
        }
      }
      menu.item(withTag: 51)?.state = workspace?.gallery == false ? .on : .off
      menu.item(withTag: 52)?.state = workspace?.gallery == true ? .on : .off
    }
  }
}

@MainActor final class MainSplit: NSSplitViewController, NSToolbarDelegate, NSSearchFieldDelegate {
  private weak var w: Workspace?
  let sidebar = Sidebar()
  let detail = NoteDetail()
  let list = NativeNoteList.makeScroll()
  let gallery = GalleryView()
  let center = NSView()
  let countLabel = NSTextField(labelWithString: "")
  let search = NSSearchToolbarItem(itemIdentifier: .init("search"))
  let toolbar = NSToolbar(identifier: "Inkblot")
  let failure = ClickButton("") {}
  private var buttons = [String: ClickButton]()
  private var picker: NSSharingServicePicker?
  private var showingGallery = false
  func install(_ w: Workspace) {
    self.w = w
    let size = w.window.contentView!.bounds.size
    splitView.isVertical = true
    splitView.dividerStyle = .thin
    view.frame = NSRect(origin: .zero, size: size)
    func add(
      _ v: NSView, _ min: CGFloat, _ initial: CGFloat, _ max: CGFloat? = nil, side: Bool = false
    ) {
      let vc = NSViewController()
      vc.view = v
      v.frame = NSRect(x: 0, y: 0, width: initial, height: size.height)
      let item =
        side ? NSSplitViewItem(sidebarWithViewController: vc) : NSSplitViewItem(viewController: vc)
      item.minimumThickness = min
      if let max {
        item.maximumThickness = max
        item.holdingPriority = .defaultHigh
      }
      item.canCollapse = side
      addSplitViewItem(item)
    }
    let mid = NSView()
    countLabel.alignment = .center
    countLabel.font = .systemFont(ofSize: 11)
    countLabel.textColor = .secondaryLabelColor
    for v in [center, countLabel] {
      mid.addSubview(v)
      v.translatesAutoresizingMaskIntoConstraints = false
    }
    center.fill(list)
    NSLayoutConstraint.activate([
      center.leadingAnchor.constraint(equalTo: mid.leadingAnchor),
      center.trailingAnchor.constraint(equalTo: mid.trailingAnchor),
      center.topAnchor.constraint(equalTo: mid.safeAreaLayoutGuide.topAnchor),
      center.bottomAnchor.constraint(equalTo: countLabel.topAnchor),
      countLabel.bottomAnchor.constraint(equalTo: mid.bottomAnchor),
      countLabel.heightAnchor.constraint(equalToConstant: 27),
      countLabel.centerXAnchor.constraint(equalTo: mid.centerXAnchor),
    ])
    add(sidebar.scroll, 184, 200, 350, side: true)
    add(mid, 215, 270, 500)
    add(detail, 380, max(380, size.width - 472))
    w.window.contentViewController = self
    search.searchField.placeholderString = "검색"
    search.searchField.delegate = self
    search.searchField.sendsSearchStringImmediately = true
    toolbar.delegate = self
    toolbar.allowsUserCustomization = true
    toolbar.autosavesConfiguration = Session.demo == nil
    toolbar.displayMode = .iconOnly
    w.window.toolbarStyle = .unified
    w.window.toolbar = toolbar
    w.window.titleVisibility = Session.demo == nil ? .hidden : .visible
    splitView.setPosition(200, ofDividerAt: 0)
    splitView.setPosition(471, ofDividerAt: 1)
    if Session.demo == nil { splitView.autosaveName = "InkblotColumns" }
    failure.handler = { [weak w] in w?.store.save() }
    failure.isHidden = true
    view.addSubview(failure)
    failure.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      failure.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      failure.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6),
      failure.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor),
    ])
  }
  func focusSearch() {
    if !toolbar.items.contains(where: { $0.itemIdentifier == search.itemIdentifier }) {
      toolbar.insertItem(withItemIdentifier: search.itemIdentifier, at: toolbar.items.count)
    }
    search.beginSearchInteraction()
    view.window?.makeFirstResponder(search.searchField)
  }
  func controlTextDidChange(_ obj: Notification) { w?.query = search.searchField.stringValue }
  func searchFieldDidEndSearching(_ sender: NSSearchField) { w?.query = sender.stringValue }
  func update(_ w: Workspace) {
    if search.searchField.stringValue != w.query { search.searchField.stringValue = w.query }
    sidebar.update(w)
    let model = w.listing()
    if showingGallery != w.gallery {
      center.subviews.forEach { $0.removeFromSuperview() }
      center.fill(w.gallery ? gallery.scroll : list)
      showingGallery = w.gallery
    }
    if w.gallery {
      gallery.update(model)
    } else {
      (list.documentView as? NotesTable)?.update(model)
    }
    countLabel.stringValue = w.batch.isEmpty ? "메모 \(w.results.count)개" : "\(w.batch.count)개 선택"
    for key in ["format", "task", "table", "insert", "file"] {
      buttons[key]?.isEnabled = w.editable
    }
    buttons["share"]?.isEnabled = w.current != nil && w.current?.deleted == nil
    for key in ["trash"] { buttons[key]?.isEnabled = w.current != nil }
    buttons["gallery"]?.image = NSImage(
      systemSymbolName: w.gallery ? "list.bullet" : "square.grid.2x2",
      accessibilityDescription: "보기 전환")
    failure.isHidden = w.store.error.isEmpty
    if !failure.isHidden { failure.title = w.store.error + " · 다시 저장" }
    detail.update(w)
  }
  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    [
      "sidebar", "folder", "gallery", "trash", "new", "space", "format", "task", "table", "insert",
      "file", "share", "more", "search",
    ].map { $0 == "space" ? .flexibleSpace : .init($0) }
  }
  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    toolbarDefaultItemIdentifiers(toolbar)
  }
  func toolbar(
    _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
    willBeInsertedIntoToolbar flag: Bool
  ) -> NSToolbarItem? {
    if id == search.itemIdentifier { return search }
    let specs = [
      "sidebar": ("사이드바", "sidebar.left"), "folder": ("새로운 스마트 폴더", "folder.badge.gearshape"),
      "gallery": ("보기 전환", "square.grid.2x2"), "trash": ("삭제", "trash"),
      "new": ("새로운 메모", "square.and.pencil"), "format": ("서식", "textformat"),
      "task": ("체크리스트", "checklist"), "table": ("표", "tablecells"), "insert": ("삽입", "plus.circle"),
      "file": ("첨부", "paperclip"), "share": ("공유", "square.and.arrow.up"),
      "more": ("더 보기", "ellipsis.circle"),
    ]
    guard let spec = specs[id.rawValue] else { return nil }
    let item = NSToolbarItem(itemIdentifier: id)
    item.label = spec.0
    item.paletteLabel = spec.0
    item.toolTip = spec.0
    let button = ClickButton(spec.0, icon: spec.1) { [weak self] in self?.invoke(id.rawValue) }
    item.view = button
    item.autovalidates = false
    if flag {
      buttons[id.rawValue] = button
      w?.invalidate()
    }
    return item
  }
  func populateInsert(_ menu: NSMenu) {
    guard let w else { return }
    let editor = w.controller.view as? TreeTextView
    for (title, action) in TreeTextView.actions {
      if action == "up" {
        menu.addItem(.separator())
        if editor?.taskCommands(menu) == true { menu.addItem(.separator()) }
      }
      menu.command(title) { [weak editor] in editor?.run(action) }
      if action == "table" {
        let table = NSMenu()
        if editor?.tableCommands(table) == true {
          menu.addItem(withTitle: "표 편집", action: nil, keyEquivalent: "").submenu = table
        }
      }
    }
    menu.addItem(.separator())
    menu.command("손글씨 및 스케치…") { if let n = w.current { w.media = MediaTarget(note: n.id) } }
  }
  func invoke(_ key: String) {
    guard let w, let button = buttons[key] else { return }
    let menu = NSMenu()
    switch key {
    case "sidebar": toggleSidebar(nil)
    case "folder": w.perform(.smart)
    case "gallery": w.gallery.toggle()
    case "trash":
      if !w.batch.isEmpty { w.applySelection(w.batch) } else if let n = w.current { w.delete(n) }
    case "new": w.create()
    case "task": w.format(.task)
    case "table":
      if (w.controller.view as? TreeTextView)?.tableCommands(menu) != true { w.format(.table) }
    case "share":
      if let n = w.current, n.deleted == nil {
        picker = NSSharingServicePicker(items: [n.document.plain])
        picker?.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
      }
    case "format":
      for group in Style.groups {
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        for style in group {
          menu.command(style.rawValue) { w.format(style) }
          if style == .code {
            menu.command("코드 블록") { (w.controller.view as? TreeTextView)?.run("codeBlock") }
          }
        }
      }
    case "insert": populateInsert(menu)
    case "file":
      menu.command("첨부 파일 추가…") { w.perform(.attach) }
      menu.command("손글씨 및 스케치…") { if let n = w.current { w.media = MediaTarget(note: n.id) } }
    case "more":
      if let n = w.current {
        NotesTable.populate(menu, n, w)
        menu.addItem(.separator())
      }
      menu.command(Action.load.rawValue) { w.perform(.load) }
      menu.command("제목순 정렬") { w.alphabetical.toggle() }.state = w.alphabetical ? .on : .off
      let sizes = menu.branch("텍스트 크기")
      for pt in [13, 15, 17, 19, 22] {
        sizes.command("\(pt) pt") { w.size = Double(pt) }.state = w.size == Double(pt) ? .on : .off
      }
    default: break
    }
    if menu.numberOfItems > 0 {
      menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 4), in: button)
    }
  }
}

extension Style {
  fileprivate static let groups: [[Style]] = [
    [.title, .heading, .sub, .plain],
    [.bold, .italic, .underline, .strike, .highlight],
    [.code, .link],
    [.bullet, .number, .task, .quote, .table],
  ]
}
