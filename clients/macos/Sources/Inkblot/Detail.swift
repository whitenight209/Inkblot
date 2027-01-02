import AppKit
import UniformTypeIdentifiers

extension Workspace {
  var editable: Bool { current?.canEdit == true }
  func edit(_ id: UUID, change: (inout Note) -> Void) {
    store.editContent(id, change: change)
  }
  func uncheckAll(_ n: Note) {
    guard n.canEdit else { return }
    if current?.id == n.id, let tree = controller.view as? TreeTextView { tree.run("uncheck"); return }
    do {
      let session = try TreeEditor(document: n.document.json)
      let frame = try session.command(action: "uncheck", start: 0, end: 0, value: "")
      let doc = try DocumentNode.decode(frame.document)
      edit(n.id) { $0.document = doc; $0.updated = Date() }
    } catch { message = error.localizedDescription }
  }
  func organize(_ id: UUID, _ command: NoteCommand, folder: UUID? = nil) {
    guard let i = store.db.notes.firstIndex(where: { $0.id == id }),
      !closed(store.db.notes[i].folder), folder.map(closed) != true else { return }
    do { store.db.notes[i] = try store.db.notes[i].applying(command, folder: folder) }
    catch { message = "메모 변경 실패" }
  }
  func insertEmbed(_ kind: InsertKind) {
    guard editable else { return }
    mode = .rich
    let id = selection
    DispatchQueue.main.async { [self] in
      if editable && selection == id { (controller.view as? RichView)?.insertBlock(kind) }
    }
  }
  func format(_ style: Style) {
    guard editable, let tree = controller.view as? TreeTextView else { return }
    tree.format(style)
  }
  func create(body: String = "", attachments: [Attachment] = [], folder: UUID? = nil) {
    let target = folder ?? destination
    if closed(target) {
      guard enterFolder(target) else { return }
      scope = .folder(target)
    }
    let extra = scope?.selectedTags.sorted() ?? []
    guard var n = try? db.newNote(in: target, body: body, extra: extra) else {
      message = "메모 생성 실패"
      return
    }
    n.attachments = attachments
    if scope == .trash { scope = .all }
    openNewNote(n)
  }
  private func openNewNote(_ n: Note) {
    query = ""
    window.makeFirstResponder(nil)
    store.db.notes.append(n)
    selection = n.id
    if mode == .preview { mode = .rich }
    DispatchQueue.main.async { [self] in controller.focus() }
  }
  func duplicate(_ n: Note) {
    guard !closed(n.folder) else { return }
    scope = .folder(n.folder)
    var copy = Note(folder: n.folder, attachments: n.attachments)
    copy.document = n.document
    copy.assignedTags = n.assignedTags
    openNewNote(copy)
  }
  func move(_ id: UUID, to folder: UUID) {
    organize(id, .move, folder: folder)
    if selection == id && !results.contains(where: { $0.id == id }) { selectFirst() }
  }
  @discardableResult
  func applySelection(_ ids: Set<UUID>, to folder: UUID? = nil) -> Bool {
    guard !ids.isEmpty, folder.map(closed) != true,
      !locks.configured || ids.isSubset(of: Set(visibleLibrary.notes.map(\.id)))
    else { return false }
    let trash = scope == .trash
    if folder == nil && (trash || ids.count > 1) {
      let title = "메모 \(ids.count)개를 " + (trash ? "영구 삭제할까요?" : "삭제할까요?")
      guard confirm(title, trash ? "삭제한 메모는 복구할 수 없습니다." : "최근 삭제된 항목으로 이동합니다.") else { return false }
    }
    do {
      let result = try editSelection(library: db.coreJSON(), ids: ids.map(\.uuidString),
                                     inTrash: trash, folder: folder?.uuidString)
      store.db = try Library.fromCore(result)
      batch = []
      if !results.contains(where: { $0.id == selection }) { selectFirst() }
      return true
    } catch {
      message = "목록이 변경되었습니다. 다시 선택하세요."
      return false
    }
  }
  func delete(_ n: Note) {
    guard !closed(n.folder) else { return }
    if n.deleted == nil {
      organize(n.id, .trash)
    } else if confirm("이 메모를 영구 삭제하겠습니까?", "삭제한 메모는 복구할 수 없습니다.") {
      store.db.notes.removeAll { $0.id == n.id }
    }
    if n.id == selection { selectFirst() }
  }
  func restore(_ n: Note) {
    organize(n.id, .restore)
    scope = .folder(n.folder)
    selection = n.id
  }
  func confirm(_ title: String, _ info: String) -> Bool {
    let a = NSAlert()
    a.messageText = title
    a.informativeText = info
    a.addButton(withTitle: "삭제").hasDestructiveAction = true
    a.addButton(withTitle: "취소").keyEquivalent = "\r"
    return a.runModal() == .alertFirstButtonReturn
  }
  func folderDialog(folder: Folder? = nil, parent: UUID? = nil) {
    let alert = NSAlert()
    alert.messageText = folder != nil ? "이름 변경" : parent == nil ? "새로운 폴더" : "새로운 하위 폴더"
    let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 292, height: 28))
    name.stringValue = folder?.name ?? ""
    name.placeholderString = "이름"
    name.usesSingleLineMode = true
    name.bezelStyle = .roundedBezel
    alert.accessoryView = name
    alert.addButton(withTitle: folder == nil ? "만들기" : "저장")
    alert.addButton(withTitle: "취소").keyEquivalent = "\u{1b}"
    alert.layout()
    alert.window.initialFirstResponder = name
    alert.window.makeFirstResponder(name)
    name.selectText(nil)
    #if DEBUG
      if isRegression { measureDialog(alert, name) }
    #endif
    while alert.runModal() == .alertFirstButtonReturn {
      let title = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !title.isEmpty, !db.folders.contains(where: { $0.name == title && $0.id != folder?.id })
      else {
        alert.informativeText = "중복되지 않는 폴더 이름을 입력하세요."
        name.selectText(nil)
        continue
      }
      if let folder {
        guard let i = db.folders.firstIndex(where: { $0.id == folder.id }) else { return }
        store.db.folders[i].name = title
        return
      }
      if let parent, !db.folders.contains(where: { $0.id == parent }) || closed(parent) { return }
      let raw = createFolder(name: title, parent: parent?.uuidString)
      guard let created = try? JSONDecoder().decode(Folder.self, from: Data(raw.utf8)) else {
        message = "폴더 생성 실패"
        return
      }
      store.db.folders.append(created)
      sidebarSelection.wrappedValue = .folder(created.id)
      return
    }
  }
  func perform(_ action: Action) {
    switch action {
    case .new: create()
    case .folder: folderDialog()
    case .duplicate: if let current, current.deleted == nil { duplicate(current) }
    case .pin:
      if let current, current.deleted == nil { organize(current.id, .pin) }
    case .save: store.save()
    case .search: shell.focusSearch()
    case .mode:
      guard editable else { return }
      mode = mode == .rich ? .source : mode == .source ? .split : mode == .split ? .preview : .rich
    case .portable: exporting = current
    case .html:
      if let current {
        let name = String(current.title.prefix(60)).replacingOccurrences(of: "/", with: "-")
        let html = "<!doctype html><meta charset=utf-8>" + markdownHtml(source: current.body)
        write(Data(html.utf8), name: name + ".html")
      }
    case .export: if let current { export(current) }
    case .load, .attach:
      let attach = action == .attach
      guard !attach || editable else { return }
      let panel = NSOpenPanel()
      panel.allowsMultipleSelection = true
      panel.allowedContentTypes =
        attach
        ? [.data]
        : [
          UTType(filenameExtension: "md") ?? .text, .plainText, .html,
          UTType(filenameExtension: "markdown") ?? .text,
        ]
      guard panel.runModal() == .OK else { return }
      for url in panel.urls {
        do {
          if attach, let n = current {
            guard
              (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 10_485_760
            else {
              message = "첨부 파일은 10 MB까지 가능합니다."
              continue
            }
            let file = Attachment(name: url.lastPathComponent, data: try Data(contentsOf: url))
            edit(n.id) {
              $0.attachments.append(file)
              $0.updated = Date()
            }
          } else {
            let text = try String(contentsOf: url, encoding: .utf8)
            let html = ["html", "htm"].contains(url.pathExtension.lowercased())
            let source = html ? try htmlMarkdown(source: text) : text
            create(body: source.replacingOccurrences(of: "\r\n", with: "\n"))
          }
        } catch { message = error.localizedDescription }
      }
    }
  }
  func export(_ n: Note) {
    let name = String(n.title.prefix(60)).replacingOccurrences(of: "/", with: "-")
    write(Data(n.body.utf8), name: name + ".md")
  }
  func saveAttachment(_ a: Attachment) { write(a.data, name: a.name) }
  func write(_ data: Data, name: String) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = name
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do { try data.write(to: url, options: .atomic) } catch { message = error.localizedDescription }
  }
}

enum NotePanes {
  static func leftWidth(total: CGFloat, fraction: CGFloat) -> CGFloat {
    let available = max(0, total - 1)
    let minimum = min(240, available / 2)
    return min(available - minimum, max(minimum, available * fraction))
  }
}
