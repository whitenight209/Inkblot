import AppKit

@MainActor final class Sidebar: NSOutlineView, NSOutlineViewDelegate, NSOutlineViewDataSource {
  final class Node: NSObject {
    let scope: Scope?
    let name: String
    let icon: String
    var children: [Node]
    init(_ scope: Scope?, _ name: String, _ icon: String, _ children: [Node] = []) {
      self.scope = scope
      self.name = name
      self.icon = icon
      self.children = children
    }
  }
  lazy var scroll: NSScrollView = {
    let scroll = NSScrollView()
    let column = NSTableColumn(identifier: .init("folders"))
    addTableColumn(column)
    outlineTableColumn = column
    headerView = nil
    setAccessibilityLabel("폴더 및 태그")
    style = .sourceList
    rowHeight = 28
    autoresizesOutlineColumn = false
    columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    backgroundColor = .clear
    delegate = self
    dataSource = self
    registerForDraggedTypes([.string])
    scroll.hasVerticalScroller = true
    scroll.useSmallScrollers()
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    scroll.documentView = self
    return scroll
  }()
  weak var w: Workspace?
  var roots = [Node]()
  var folders = [Folder](), smart = [Smart](), tags = [String]()
  var counts = [Scope: Int]()
  var syncing = false
  private var combined: Scope?
  private var accessRevision: UInt64 = 0
  func update(_ w: Workspace) {
    self.w = w
    syncing = true
    defer { syncing = false }
    let db = w.visibleLibrary
    let index = w.listings
    let filter = (w.scope?.selectedTags.count ?? 0) > 1 ? w.scope : nil
    let rebuild = combined != filter ||
      accessRevision != w.locks.revision || folders != db.folders || smart != db.smart
      || tags != index.tags
    if rebuild {
      accessRevision = w.locks.revision
      folders = db.folders
      smart = db.smart
      tags = index.tags
      combined = filter
      counts.removeAll()
      let groups = Dictionary(grouping: folders, by: { $0.parent })
      func children(_ parent: UUID?) -> [Node] {
        (groups[parent] ?? []).map { folder in
          let icon =
            w.locks.contains(folder.id)
            ? (w.closed(folder.id) ? "lock.fill" : "lock.open") : "folder"
          return Node(.folder(folder.id), folder.name, icon, children(folder.id))
        }
      }
      roots =
        [
          Node(nil, Session.demo == nil ? "나의 Mac" : "임시 보관함 · 테스트 전용", ""),
          Node(.all, "모든 메모", "tray.full"),
        ] + children(nil)
      roots += smart.map { Node(.smart($0.id), $0.name, "folder.badge.gearshape") }
      roots.append(Node(.trash, "최근 삭제된 항목", "trash"))
      if !tags.isEmpty {
        roots.append(Node(nil, "태그", ""))
        if let filter {
          let title = filter.matchesAny ? "하나 이상 포함" : "모두 포함"
          roots.append(Node(filter, title, "line.3.horizontal.decrease.circle"))
        }
        roots += tags.map { Node(.tag($0), $0, filter?.selectedTags.contains($0) == true ? "checkmark.circle.fill" : "number") }
      }
      reloadData()
    }
    var i = 0
    while i < numberOfRows {
      defer { i += 1 }
      guard let node = item(atRow: i) as? Node, let scope = node.scope else { continue }
      if case .folder(let id) = scope, !node.children.isEmpty {
        if w.collapsed.contains(id) {
          collapseItem(node)
        } else if !isItemExpanded(node) {
          expandItem(node)
        }
      }
      let total = documentCount(scope, w)
      if !rebuild && counts[scope] != total {
        reloadData(forRowIndexes: IndexSet(integer: i), columnIndexes: [0])
      }
      counts[scope] = total
      if scope == w.scope && selectedRow != i {
        selectRowIndexes([i], byExtendingSelection: false)
        scrollRowToVisible(i)
      }
    }
  }
  // Only the folder's direct, live count is public. Keep every other scope filtered.
  private func documentCount(_ scope: Scope, _ w: Workspace) -> Int {
    if case .folder = scope { return w.store.listings.count(scope) }
    return w.listings.count(scope)
  }

  func outlineView(_ v: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
    ((item as? Node)?.children ?? roots).count
  }
  func outlineView(_ v: NSOutlineView, child i: Int, ofItem item: Any?) -> Any {
    ((item as? Node)?.children ?? roots)[i]
  }
  func outlineView(_ v: NSOutlineView, isItemExpandable item: Any) -> Bool {
    (item as? Node)?.children.isEmpty == false
  }
  func outlineView(_ v: NSOutlineView, isGroupItem item: Any) -> Bool {
    (item as? Node)?.scope == nil
  }
  func outlineView(_ v: NSOutlineView, shouldSelectItem item: Any) -> Bool {
    (item as? Node)?.scope != nil
  }
  func outlineView(_ v: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
    guard let n = item as? Node else { return nil }
    guard let scope = n.scope, let w else {
      let label = NSTextField(labelWithString: n.name)
      label.lineBreakMode = .byTruncatingTail
      label.toolTip = n.name
      return label
    }
    let cell = SidebarCell(n, count: documentCount(scope, w))
    if case .tag = scope { cell.toolTip = "⌘ 클릭으로 여러 태그 선택" }
    return cell
  }

  // Limit the indentation before deep descendants push the count offscreen.
  private func indentOverflow(_ row: Int) -> CGFloat {
    guard row >= 0 && row < numberOfRows else { return 0 }
    let depth = CGFloat(max(0, level(forRow: row)))
    return max(0, depth * indentationPerLevel - max(0, bounds.width - 139))
  }

  override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
    var frame = super.frameOfCell(atColumn: column, row: row)
    let overflow = indentOverflow(row)
    if overflow > 0 {
      frame.origin.x -= overflow
      frame.size.width += overflow
    }
    return frame
  }

  // Center the native disclosure glyph in our taller source-list rows.
  override func frameOfOutlineCell(atRow row: Int) -> NSRect {
    var frame = super.frameOfOutlineCell(atRow: row)
    guard !frame.isEmpty else { return frame }
    frame.origin.x -= indentOverflow(row)
    let height = min(frame.height, 18)
    frame.origin.y = frame.midY - height / 2
    frame.size.height = height
    return frame
  }
  func outlineViewSelectionDidChange(_ n: Notification) {
    if !syncing, let scope = (item(atRow: selectedRow) as? Node)?.scope {
      w?.sidebarSelection.wrappedValue = scope
    }
  }
  func outlineViewItemDidCollapse(_ n: Notification) {
    guard !syncing, let w, case .folder(let id) = (n.userInfo?["NSObject"] as? Node)?.scope else {
      return
    }
    w.collapsed.insert(id)
    if case .folder(let child) = w.scope, w.db.ancestors(child).contains(where: { $0.id == id }) {
      w.sidebarSelection.wrappedValue = .folder(id)
    }
  }
  func outlineViewItemDidExpand(_ n: Notification) {
    if !syncing, case .folder(let id) = (n.userInfo?["NSObject"] as? Node)?.scope {
      w?.collapsed.remove(id)
    }
  }
  func outlineView(
    _ v: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
    proposedChildIndex index: Int
  ) -> NSDragOperation {
    guard info.draggingSource is NotesTable, case .folder(let id) = (item as? Node)?.scope,
      w?.closed(id) == false
    else {
      return []
    }
    setDropItem(item, dropChildIndex: NSOutlineViewDropOnItemIndex)
    return .move
  }
  func outlineView(
    _ v: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int
  ) -> Bool {
    guard info.draggingSource is NotesTable, case .folder(let dest) = (item as? Node)?.scope,
      let items = info.draggingPasteboard.pasteboardItems, !items.isEmpty, let w
    else { return false }
    let ids = Set(items.compactMap { UUID(uuidString: $0.string(forType: .string) ?? "") })
    guard ids.count == items.count else { return false }
    return w.applySelection(ids, to: dest)
  }
  private func filterOptions(_ menu: NSMenu, _ w: Workspace, _ tags: Set<String>, _ any: Bool) {
    for option in [false, true] {
      menu.command(option ? "하나 이상 포함" : "모두 포함") {
        w.selectTags(tags, any: option)
      }.state = any == option ? .on : .off
    }
    menu.command("스마트 폴더로 저장…") {
      w.folderDialog(smart: true, initialTags: tags, matchAny: any)
    }
  }

  override func mouseDown(with event: NSEvent) {
    if event.modifierFlags.contains(.command), let w,
      case .tag(let tag) = (item(atRow: row(at: convert(event.locationInWindow, from: nil))) as? Node)?.scope {
      w.selectTags((w.scope?.selectedTags ?? []).symmetricDifference([tag]), any: w.scope?.matchesAny == true)
      return
    }
    super.mouseDown(with: event)
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    guard let w else { return nil }
    let menu = NSMenu()
    switch (item(atRow: row(at: convert(event.locationInWindow, from: nil))) as? Node)?.scope {
    case .folder(let id):
      guard let f = folders.first(where: { $0.id == id }) else { return nil }
      if w.locks.contains(id) {
        if w.closed(id) {
          menu.command("폴더 열기…") { w.sidebarSelection.wrappedValue = .folder(id) }
        } else {
          menu.command("지금 잠그기") { w.closeFolders() }
        }
        menu.command("폴더 잠금 해제…") { w.removeLock(f) }
        menu.command("공용 비밀번호 변경…") { w.changeFolderPassword() }
        if w.closed(id) { return menu }
      } else {
        menu.command(w.locks.configured ? "폴더 잠그기" : "폴더 잠그기…") { w.lockFolder(f) }
      }
      menu.addItem(.separator())
      menu.command("기본 태그 편집…") { w.editTags(.folder(id)) }
      menu.command("새로운 하위 폴더…") { w.folderDialog(parent: id) }
      menu.command("이름 변경…") { w.folderDialog(folder: f) }
      if id != folders.first?.id && !w.locks.contains(id) {
        let move = menu.branch("폴더 이동")
        move.command("최상위") { w.store.db.reparent(id, to: nil) }
        for dest in w.destinations
        where dest.id != id && !w.db.ancestors(dest.id).contains(f) {
          move.command(w.db.path(dest)) {
            w.store.db.reparent(id, to: dest.id)
            w.collapsed.subtract((w.db.ancestors(dest.id) + [dest]).map { $0.id })
          }
        }
        menu.command("폴더 삭제…") {
          if w.confirm("‘" + f.name + "’ 폴더를 삭제하겠습니까?", "메모는 기본 폴더로, 하위 폴더는 한 단계 위로 이동합니다.") {
            w.store.db.removeFolder(id)
            w.scope = .all
          }
        }
      }
    case .tag(let tag):
      let selection = w.scope?.selectedTags ?? []
      let any = w.scope?.matchesAny == true
      let next = selection.symmetricDifference([tag])
      menu.command(selection.contains(tag) ? "필터에서 제거" : "태그 필터에 추가") {
        w.selectTags(next, any: any)
      }
      if selection.count > 1 { filterOptions(menu, w, selection, any) }
      menu.addItem(.separator())
    case .tags(let selection, let any):
      filterOptions(menu, w, selection, any)
      menu.addItem(.separator())
    case .smart(let id):
      menu.command("조건 편집…") { w.folderDialog(smart: true, rule: w.db.smart.first { $0.id == id }) }
      menu.command("스마트 폴더 삭제…") {
        if w.confirm("스마트 폴더를 삭제하겠습니까?", "메모는 유지됩니다.") {
          w.store.db.smart.removeAll { $0.id == id }
          w.scope = .all
        }
      }
    default: break
    }
    menu.command("새로운 폴더…") { w.perform(.folder) }
    menu.command("새로운 스마트 폴더…") { w.perform(.smart) }
    return menu
  }
}

@MainActor final class SidebarCell: NSTableCellView {
  let count = NSTextField(labelWithString: "")
  init(_ node: Sidebar.Node, count value: Int) {
    super.init(frame: .zero)
    let icon = NSImageView()
    icon.image = NSImage(systemSymbolName: node.icon, accessibilityDescription: nil)
    icon.contentTintColor = .controlAccentColor
    icon.symbolConfiguration = .init(pointSize: 13, weight: .regular)
    let label = NSTextField(labelWithString: node.name)
    label.font = .systemFont(ofSize: 13)
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 1
    label.toolTip = node.name
    count.stringValue = String(value)
    count.setAccessibilityLabel("메모 \(value)개")
    count.alignment = .center
    count.maximumNumberOfLines = 1
    count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    count.textColor = .secondaryLabelColor
    for v in [icon, label, count] { addSubview(v) }
    imageView = icon
    textField = label
    if node.icon == "lock.fill" { label.setAccessibilityLabel(node.name + " 잠김") }
  }
  required init?(coder: NSCoder) { nil }

  override func layout() {
    super.layout()
    // Center the digits inside a padded field. A tight, right-aligned source-list
    // label clips the trailing ink of 0, 3 and 8 on macOS 26.
    let right = bounds.width - 2
    let countWidth = ceil(count.intrinsicContentSize.width) + 10
    count.frame = NSRect(x: right - countWidth, y: bounds.midY - 8, width: countWidth, height: 16)
    imageView?.frame = NSRect(x: 3, y: bounds.midY - 9, width: 18, height: 18)
    textField?.frame = NSRect(
      x: 26, y: bounds.midY - 8,
      width: max(0, right - 26 - countWidth - 1), height: 16)
  }
}

@MainActor
final class GalleryView: NSCollectionView, NSCollectionViewDataSource {
  // NSCollectionView forwards its internal display callbacks to its delegate.
  // Assigning the collection itself here recursively forwards willDisplayItem.
  final class Selection: NSObject, NSCollectionViewDelegate {
    func collectionView(_ view: NSCollectionView, didSelectItemsAt paths: Set<IndexPath>) {
      guard let gallery = view as? GalleryView, let i = paths.first?.item,
        gallery.notes.indices.contains(i)
      else { return }
      gallery.w?.selection = gallery.notes[i].id
    }
  }
  private let selectionDelegate = Selection()
  final class Card: NSCollectionViewItem {
    override func loadView() {
      view = GalleryBackground()
      view.wantsLayer = true
      view.layer?.cornerRadius = 10
      let label = NSTextField(wrappingLabelWithString: "")
      label.maximumNumberOfLines = 5
      label.lineBreakMode = .byTruncatingTail
      view.fill(label, inset: 12)
      textField = label
      paint()
    }
    override var isSelected: Bool { didSet { paint() } }
    func paint() {
      (view as? GalleryBackground)?.selected = isSelected
    }
  }
  final class GalleryBackground: NSView {
    var selected = false { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
      let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 12, yRadius: 12)
      (selected
        ? NSColor.controlAccentColor.withAlphaComponent(0.12)
        : NSColor.labelColor.withAlphaComponent(0.035)).setFill()
      card.fill()
      (selected ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
      card.lineWidth = selected ? 1.5 : 0.5
      card.stroke()
    }
  }
  lazy var scroll: NSScrollView = {
    let scroll = NSScrollView()
    collectionViewLayout = NSCollectionViewCompositionalLayout { _, environment in
      let columns = environment.container.effectiveContentSize.width >= 394 ? 2 : 1
      let size = NSCollectionLayoutSize(
        widthDimension: .fractionalWidth(1), heightDimension: .absolute(126))
      let item = NSCollectionLayoutItem(layoutSize: size)
      let group = NSCollectionLayoutGroup.horizontal(
        layoutSize: size, subitem: item, count: columns)
      group.interItemSpacing = .fixed(10)
      let section = NSCollectionLayoutSection(group: group)
      section.interGroupSpacing = 10
      section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
      return section
    }
    register(Card.self, forItemWithIdentifier: .init("card"))
    delegate = selectionDelegate
    dataSource = self
    setAccessibilityLabel("메모 갤러리")
    scroll.autohidesScrollers = true
    isSelectable = true
    scroll.documentView = self
    scroll.hasVerticalScroller = true
    scroll.useSmallScrollers()
    return scroll
  }()
  var notes = [Note]()
  weak var w: Workspace?
  func update(_ model: NativeNoteList) {
    w = model.workspace
    let next = model.sections.flatMap { $0.notes }
    if next.map({ $0.id }) != notes.map({ $0.id }) {
      notes = next
      reloadData()
    } else {
      let changed = notes.indices.filter {
        notes[$0].updated != next[$0].updated || notes[$0].status != next[$0].status
          || notes[$0].pinned != next[$0].pinned
      }
      notes = next
      if !changed.isEmpty { reloadItems(at: Set(changed.map { IndexPath(item: $0, section: 0) })) }
    }
    if let i = notes.firstIndex(where: { $0.id == w?.selection }) {
      let path = IndexPath(item: i, section: 0)
      if !selectionIndexPaths.contains(path) {
        selectItems(at: [path], scrollPosition: .nearestVerticalEdge)
      }
    }
  }
  func collectionView(_ view: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
    notes.count
  }
  func collectionView(_ view: NSCollectionView, itemForRepresentedObjectAt path: IndexPath)
    -> NSCollectionViewItem
  {
    let card = makeItem(withIdentifier: .init("card"), for: path)
    let n = notes[path.item]
    let lines = w?.listings.lines(for: n) ?? []
    let text = NSMutableAttributedString()
    func append(_ string: String, _ font: NSFont, _ color: NSColor, _ spacing: CGFloat) {
      let paragraph = NSMutableParagraphStyle()
      paragraph.paragraphSpacing = spacing
      paragraph.lineSpacing = 2
      text.append(
        NSAttributedString(
          string: string,
          attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph,
          ]))
    }
    let metadata = (w?.group(n) ?? "") + " · " + (n.deleted == nil ? n.status.title : "최근 삭제됨")
    append(metadata + "\n", .systemFont(ofSize: 11, weight: .medium), .secondaryLabelColor, 5)
    append(
      (lines.first ?? "새로운 메모") + "\n", .systemFont(ofSize: 14, weight: .semibold), .labelColor, 3)
    append(
      lines.dropFirst().joined(separator: " "), .systemFont(ofSize: 12), .secondaryLabelColor, 0)
    card.textField?.attributedStringValue = text
    return card
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    guard let i = indexPathForItem(at: convert(event.locationInWindow, from: nil))?.item, let w
    else { return nil }
    let menu = NSMenu()
    NotesTable.populate(menu, notes[i], w)
    return menu
  }
}
