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
    style = .sourceList
    rowHeight = 28
    columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    backgroundColor = .clear
    delegate = self
    dataSource = self
    registerForDraggedTypes([.string])
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    scroll.documentView = self
    return scroll
  }()
  weak var w: Workspace?
  var roots = [Node]()
  var folders = [Folder](), smart = [Smart](), tags = [String]()
  var counts = [Scope: Int]()
  var syncing = false
  func update(_ w: Workspace) {
    self.w = w
    syncing = true
    defer { syncing = false }
    let db = w.db
    let index = w.store.listings
    let rebuild = folders != db.folders || smart != db.smart || tags != index.tags
    if rebuild {
      folders = db.folders
      smart = db.smart
      tags = index.tags
      let groups = Dictionary(grouping: folders, by: { $0.parent })
      func children(_ parent: UUID?) -> [Node] {
        (groups[parent] ?? []).map { Node(.folder($0.id), $0.name, "folder", children($0.id)) }
      }
      roots =
        [
          Node(nil, Session.demo == nil ? "나의 Mac" : "임시 보관함 · 테스트 전용", ""),
          Node(.all, "모든 메모", "tray.full"),
        ] + children(nil)
      roots += smart.map { Node(.smart($0.id), $0.name, "folder.badge.gearshape") }
      roots.append(Node(.trash, "최근 삭제된 항목", "trash"))
      if !tags.isEmpty {
        roots += [Node(nil, "태그", "")] + tags.map { Node(.tag($0), $0, "number") }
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
      if !rebuild && counts[scope] != index.count(scope) {
        reloadData(forRowIndexes: IndexSet(integer: i), columnIndexes: [0])
      }
      counts[scope] = index.count(scope)
      if scope == w.scope && selectedRow != i {
        selectRowIndexes([i], byExtendingSelection: false)
        scrollRowToVisible(i)
      }
    }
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
    let label = NSTextField(labelWithString: n.name)
    label.lineBreakMode = .byTruncatingTail
    label.toolTip = n.name
    guard let scope = n.scope, let w else { return label }
    let icon = NSImageView(
      image: NSImage(systemSymbolName: n.icon, accessibilityDescription: nil) ?? NSImage())
    icon.contentTintColor = .systemYellow
    let count = NSTextField(labelWithString: String(w.store.listings.count(scope)))
    count.textColor = .secondaryLabelColor
    count.font = .systemFont(ofSize: 12)
    label.setContentHuggingPriority(.defaultLow, for: .horizontal)
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return NSStackView(views: [icon, label, count])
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
    guard info.draggingSource is NotesTable, case .folder = (item as? Node)?.scope else {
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
  override func menu(for event: NSEvent) -> NSMenu? {
    guard let w else { return nil }
    let menu = NSMenu()
    switch (item(atRow: row(at: convert(event.locationInWindow, from: nil))) as? Node)?.scope {
    case .folder(let id):
      guard let f = folders.first(where: { $0.id == id }) else { return nil }
      menu.command("새로운 하위 폴더…") { w.folderDialog(parent: id) }
      menu.command("이름 변경…") { w.folderDialog(folder: f) }
      if id != folders.first?.id {
        let move = menu.branch("폴더 이동")
        move.command("최상위") { w.store.db.reparent(id, to: nil) }
        for dest in w.db.descendantsList()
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
      view = NSView()
      view.wantsLayer = true
      view.layer?.cornerRadius = 10
      let label = NSTextField(wrappingLabelWithString: "")
      label.maximumNumberOfLines = 6
      view.fill(label, inset: 10)
      textField = label
      paint()
    }
    override var isSelected: Bool { didSet { paint() } }
    func paint() {
      view.layer?.backgroundColor =
        (isSelected ? NSColor.systemYellow.withAlphaComponent(0.3) : NSColor.quaternaryLabelColor)
        .cgColor
    }
  }
  lazy var scroll: NSScrollView = {
    let scroll = NSScrollView()
    let flow = NSCollectionViewFlowLayout()
    flow.itemSize = NSSize(width: 180, height: 130)
    flow.sectionInset = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
    collectionViewLayout = flow
    register(Card.self, forItemWithIdentifier: .init("card"))
    delegate = selectionDelegate
    dataSource = self
    isSelectable = true
    scroll.documentView = self
    scroll.hasVerticalScroller = true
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
    let title = (n.pinned ? "📌 " : "") + (w?.group(n) ?? "") + " · " + n.status.title
    let text = NSMutableAttributedString(
      string: title + "\n",
      attributes: [
        .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor,
      ])
    for (i, line) in (w?.store.listings.lines(for: n) ?? []).enumerated() {
      text.append(
        NSAttributedString(
          string: line + "\n",
          attributes: [
            .font: NSFont.systemFont(
              ofSize: i == 0 ? 14 : 12, weight: i == 0 ? .semibold : .regular)
          ]))
    }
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
