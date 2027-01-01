import AppKit

@MainActor struct NativeNoteList {
  unowned let workspace: Workspace
  let sections: [NoteListIndex.Section]
  let showFolder: Bool
  let reveal: (UUID) -> Void

  static func makeScroll() -> NSScrollView {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.useSmallScrollers()
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    let table = NotesTable()
    let column = NSTableColumn(identifier: .init("note"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.headerView = nil
    table.style = .inset
    table.backgroundColor = .clear
    table.intercellSpacing = .init(width: 0, height: 2)
    table.allowsMultipleSelection = true
    table.allowsEmptySelection = false
    table.allowsColumnResizing = false
    table.setDraggingSourceOperationMask(.move, forLocal: true)
    table.setAccessibilityLabel("메모 목록")
    table.delegate = table
    table.dataSource = table
    scroll.documentView = table
    return scroll
  }
}

@MainActor final class NotesTable: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
  private enum Row {
    case header(String)
    case note(Note)
    var note: Note? {
      if case .note(let n) = self { return n }
      return nil
    }
  }
  private var rows = [Row]()
  private var model: NativeNoteList?
  private var updating = false
  private var pending: UUID?
  private var previous: UUID?
  private var revision: UInt64?
  private var folderNames = [UUID: String]()
  private var warming = [ObjectIdentifier: Task<Void, Never>]()

  func disconnect() {
    model = nil
    pending = nil
    for task in warming.values { task.cancel() }
    warming.removeAll()
  }
  func update(_ next: NativeNoteList) {
    updating = true
    defer { updating = false }
    let selected = next.workspace.selection
    let contextChanged = model?.showFolder != next.showFolder
    let changed =
      contextChanged || revision != next.workspace.store.revision
      || model?.sections.count != next.sections.count
      || zip(model?.sections ?? [], next.sections).contains { old, new in
        old.name != new.name || !old.notes.elementsEqual(new.notes, by: { $0.id == $1.id })
      }
    model = next
    if selected != previous { pending = nil }
    if changed {
      revision = next.workspace.store.revision
      folderNames = Dictionary(
        uniqueKeysWithValues: next.workspace.db.folders.map { ($0.id, $0.name) })
      let old = rows
      rows = next.sections.flatMap { [Row.header($0.name)] + $0.notes.map(Row.note) }
      if !contextChanged && old.count == rows.count
        && zip(old, rows).allSatisfy({ a, b in
          switch (a, b) {
          case (.header(let x), .header(let y)): return x == y
          case (.note(let x), .note(let y)): return x.id == y.id
          default: return false
          }
        })
      {
        enumerateAvailableRowViews { view, i in
          guard let cell = view.view(atColumn: 0) as? NoteListCell, let n = self.rows[i].note else {
            return
          }
          self.configure(cell, n)
        }
      } else {
        reloadData()
      }
    }
    let w = next.workspace
    if !w.batch.isEmpty {
      let indexes = IndexSet(rows.indices.filter { i in
        guard let id = rows[i].note?.id else { return false }
        return w.batch.contains(id)
      })
      if indexes.count > 1 {
        if indexes.count != w.batch.count { w.batch = Set(indexes.compactMap { rows[$0].note?.id }) }
        if indexes != selectedRowIndexes { selectRowIndexes(indexes, byExtendingSelection: false) }
        previous = selected
        return
      }
      w.batch = []
    }
    let id = pending ?? selected
    if let id, let target = rows.firstIndex(where: { $0.note?.id == id }) {
      if target != selectedRow || numberOfSelectedRows != 1 {
        selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
      }
      if previous != selected && pending == nil { scrollRowToVisible(target) }
    } else if selectedRow >= 0 {
      deselectAll(nil)
    }
    previous = selected
  }
  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
  func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { rows[row].note == nil }
  func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
    rows[row].note != nil
  }
  func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
    rows[row].note == nil ? 27 : (model?.showFolder == true ? 79 : 59)
  }
  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
    rows[row].note == nil ? nil : NoteSelectionRow()
  }
  func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
    switch rows[row] {
    case .header(let title):
      let field = NSTextField(labelWithString: title)
      field.font = .systemFont(ofSize: 12, weight: .semibold)
      field.textColor = .secondaryLabelColor
      return field
    case .note(let n):
      let key = NSUserInterfaceItemIdentifier("memo")
      let cell = makeView(withIdentifier: key, owner: nil) as? NoteListCell ?? NoteListCell()
      cell.identifier = key
      configure(cell, n)
      return cell
    }
  }
  private func configure(_ cell: NoteListCell, _ n: Note) {
    guard let model else { return }
    cell.show(
      n, lines: model.workspace.listings.lines(for: n),
      folder: model.showFolder ? folderNames[n.folder] : nil)
  }
  func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
    guard rows.indices.contains(row), let n = rows[row].note, model != nil else { return }
    let key = ObjectIdentifier(rowView)
    warming[key]?.cancel()
    warming[key] = Task { [weak self] in
      guard !Task.isCancelled else { return }
      self?.model?.reveal(n.id)
    }
  }
  func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
    warming.removeValue(forKey: ObjectIdentifier(rowView))?.cancel()
  }
  func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting?
  {
    guard let note = rows[row].note else { return nil }
    return note.id.uuidString as NSString
  }
  override func mouseDown(with event: NSEvent) {
    let index = row(at: convert(event.locationInWindow, from: nil))
    guard rows.indices.contains(index), rows[index].note != nil else { return }
    window?.makeFirstResponder(self)
    super.mouseDown(with: event)
  }
  func tableViewSelectionDidChange(_ notification: Notification) {
    guard !updating, rows.indices.contains(selectedRow), let id = rows[selectedRow].note?.id,
      let workspace = model?.workspace
    else { return }
    let selection = Set(selectedRowIndexes.compactMap { rows[$0].note?.id })
    workspace.batch = selection.count > 1 ? selection : []
    pending = id
    let origin = workspace.selection
    // Paint only the native table before starting the detail transition.
    if let item = rowView(atRow: selectedRow, makeIfNecessary: false), item.isSelected {
      item.needsDisplay = true
      item.displayIfNeeded()
    }
    DispatchQueue.main.async { [weak self] in
      guard let self, pending == id else { return }
      pending = nil
      guard let workspace = model?.workspace, workspace.selection == origin,
        rows.indices.contains(selectedRow), rows[selectedRow].note?.id == id,
        workspace.results.contains(where: { $0.id == id })
      else { return }
      workspace.selection = id
    }
  }
  override func selectAll(_ sender: Any?) {
    guard let w = model?.workspace else { return }
    w.visibleRows = max(w.visibleRows, w.results.count)
    update(w.listing())
    let indexes = IndexSet(rows.indices.filter { rows[$0].note != nil })
    selectRowIndexes(indexes, byExtendingSelection: false)
  }
  override func keyDown(with event: NSEvent) {
    if event.keyCode == 51 || event.keyCode == 117, rows.indices.contains(selectedRow),
      let n = rows[selectedRow].note, let w = model?.workspace
    {
      if w.batch.isEmpty { w.delete(n) } else { w.applySelection(w.batch) }
    } else {
      super.keyDown(with: event)
    }
  }
  override func menu(for event: NSEvent) -> NSMenu? {
    let index = row(at: convert(event.locationInWindow, from: nil))
    guard rows.indices.contains(index), let n = rows[index].note, let w = model?.workspace else {
      return nil
    }
    let menu = NSMenu()
    Self.populate(menu, n, w)
    return menu
  }
  static func populate(_ menu: NSMenu, _ n: Note, _ w: Workspace) {
    menu.autoenablesItems = false
    if w.batch.contains(n.id) {
      let ids = w.batch
      let sources = Set(w.db.notes.filter { ids.contains($0.id) }.map(\.folder))
      let move = menu.branch("메모 \(ids.count)개 이동")
      move.autoenablesItems = false
      for dest in w.destinations {
        let item = NoteMenuItem(w.db.path(dest)) { w.applySelection(ids, to: dest.id) }
        item.isEnabled = w.scope == .trash || sources != [dest.id]
        move.addItem(item)
      }
      let label = w.scope == .trash ? "영구 삭제…" : "삭제…"
      menu.command("메모 \(ids.count)개 " + label) { w.applySelection(ids) }
      return
    }
    func item(_ title: String, _ action: @escaping () -> Void) {
      menu.addItem(NoteMenuItem(title, action))
    }
    if n.deleted == nil {
      item(n.pinned ? "고정 해제" : "메모 고정") { w.organize(n.id, .pin) }
      let move = NSMenuItem(title: "다음으로 이동", action: nil, keyEquivalent: "")
      let folders = NSMenu()
      folders.autoenablesItems = false
      for f in w.destinations {
        let dest = NoteMenuItem(w.db.path(f)) { w.move(n.id, to: f.id) }
        dest.isEnabled = f.id != n.folder
        folders.addItem(dest)
      }
      move.submenu = folders
      menu.addItem(move)
      item("태그 편집…") { w.editTags(.note(n.id)) }
      item("메모 복제") { w.duplicate(n) }
      if n.canEdit { item("모두 체크 해제") { w.uncheckAll(n) } }
    } else {
      item("복구") { w.restore(n) }
    }
    menu.addItem(.separator())
    item(Action.portable.rawValue) { w.exporting = n }
    item("Markdown 내보내기…") { w.export(n) }
    item(n.deleted == nil ? "메모 삭제" : "영구 삭제…") { w.delete(n) }
  }
}

final class NoteMenuItem: NSMenuItem {
  private let run: () -> Void
  init(_ title: String, _ run: @escaping () -> Void) {
    self.run = run
    super.init(title: title, action: #selector(invoke), keyEquivalent: "")
    target = self
  }
  required init(coder: NSCoder) { fatalError() }
  @objc private func invoke() { run() }
}

final class NoteSelectionRow: NSTableRowView {
  #if DEBUG
    var selectionDrawn: (() -> Void)?
  #endif
  override func drawSelection(in dirtyRect: NSRect) {
    NSColor.controlAccentColor.withAlphaComponent(isEmphasized ? 0.19 : 0.11).setFill()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 0), xRadius: 8, yRadius: 8).fill()
    #if DEBUG
      selectionDrawn?()
    #endif
  }
}

private final class NoteListCell: NSTableCellView {
  private let title = NSTextField(labelWithString: "")
  private let pencil = NSImageView()
  private let attachment = NSImageView()
  private let folderIcon = NSImageView()
  private let status = NSTextField(labelWithString: "")
  private let summary = NSTextField(labelWithString: "")
  private let folderName = NSTextField(labelWithString: "")
  override init(frame: NSRect) {
    super.init(frame: frame)
    for (view, icon, label) in [
      (pencil, "pencil", "편집 중"), (attachment, "paperclip", "첨부"), (folderIcon, "folder", "폴더"),
    ] {
      view.image = NSImage(systemSymbolName: icon, accessibilityDescription: label)
      view.contentTintColor = .secondaryLabelColor
      addSubview(view)
    }
    for field in [title, status, summary, folderName] {
      field.lineBreakMode = .byTruncatingTail
      field.maximumNumberOfLines = 1
      field.font = .systemFont(ofSize: 12)
      field.textColor = .secondaryLabelColor
      addSubview(field)
    }
    title.font = .systemFont(ofSize: 14, weight: .semibold)
    title.textColor = .labelColor
    status.font = .systemFont(ofSize: 11, weight: .medium)
  }
  required init?(coder: NSCoder) { nil }
  override var backgroundStyle: NSView.BackgroundStyle {
    get { .normal }
    set { super.backgroundStyle = .normal }
  }
  func show(_ n: Note, lines: [String], folder: String?) {
    title.stringValue = lines.first ?? "새로운 메모"
    status.stringValue = n.deleted == nil && n.status == .published ? "게시됨" : ""
    pencil.isHidden = !n.canEdit
    attachment.isHidden = n.attachments.isEmpty
    status.textColor = .secondaryLabelColor
    status.alignment = .right
    status.toolTip = n.deleted == nil ? n.status.title : nil
    title.toolTip = title.stringValue
    let date = n.deleted ?? n.updated
    let snippet = lines.dropFirst().joined(separator: " ")
    summary.stringValue =
      date.formatted(
        date: Calendar.current.isDateInToday(date) ? .omitted : .numeric,
        time: Calendar.current.isDateInToday(date) ? .shortened : .omitted) + "   "
      + (snippet.isEmpty ? "추가 텍스트 없음" : snippet)
    folderName.stringValue = folder ?? ""
    folderIcon.isHidden = folder == nil
    folderName.isHidden = folder == nil
    needsLayout = true
  }
  override func layout() {
    super.layout()
    let width = max(0, bounds.width)
    let badge = min(width, pencil.isHidden ? (status.stringValue.isEmpty ? 0 : ceil(status.intrinsicContentSize.width) + 6) : 16)
    let top = bounds.height - 29
    func place(_ field: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat) {
      field.frame = NSRect(
        x: x, y: isFlipped ? bounds.height - y - 19 : y, width: max(0, w), height: 19)
    }
    place(title, 0, top, width - badge - (attachment.isHidden ? 5 : 23))
    place(pencil, width - badge, top, 16)
    place(attachment, width - badge - 18, top, 16)
    place(status, width - badge, top, badge)
    place(summary, 0, top - 20, width)
    place(folderIcon, 0, top - 39, 15)
    place(folderName, 20, top - 39, width - 20)
  }
}
