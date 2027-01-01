import AppKit
import Combine

@main @MainActor final class Delegate: NSObject, NSApplicationDelegate {
  static let instance = Delegate()
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    app.delegate = instance
    app.run()
  }
  var workspace: Workspace?
  private var window: NSWindow!
  func applicationDidFinishLaunching(_ notification: Notification) {
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1160, height: 740),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.title = Session.demo == nil ? "Inkblot" : "Inkblot · 임시 보관함"
    window.isReleasedWhenClosed = false
    window.contentMinSize = NSSize(width: 850, height: 500)
    window.center()
    if Session.demo == nil { window.setFrameAutosaveName("InkblotMain") }
    window.contentView = OpeningIndicator(frame: window.contentView!.bounds)
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    installMenus()
    Task {
      let root = Session.demo ?? URL.applicationSupportDirectory.appending(path: "InkblotNative")
      if Session.demo == nil {
        do {
          guard try Self.prepareLibrary(root) else { NSApp.terminate(nil); return }
        } catch {
          NSAlert(error: error).runModal()
          NSApp.terminate(nil)
          return
        }
      }
      let loaded = await Store.open(root.appending(path: Session.demo == nil ? "inkblot-v2.db" : "Library.json"))
      Session.seed(loaded)
      Self.store = loaded
      guard loaded.loaded else {
        let text = NSTextField(
          wrappingLabelWithString: "보관함 오류\n" + loaded.error + "\n" + loaded.url.path)
        self.window.contentView = text
        return
      }
      let workspace = Workspace(loaded, self.window)
      self.workspace = workspace
      workspace.start()
      if Session.demo == nil { workspace.startSync() }
      Updates.shared.start()
    }
  }
  func applicationDidResignActive(_ notification: Notification) {
    // Switching Spaces also resigns active. Keep the current editor and selection.
    Self.store?.save()
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    window.makeKeyAndOrderFront(nil)
    return true
  }
  static var store: Store?
  func applicationWillTerminate(_ notification: Notification) { Updates.shared.finish() }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    Self.store?.save()
    if Self.store?.dirty == true {
      let alert = NSAlert()
      alert.messageText = "저장할 수 없어 종료를 취소했습니다."
      alert.informativeText = Self.store?.error ?? ""
      alert.runModal()
      return .terminateCancel
    }
    return .terminateNow
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
let actionName = Notification.Name("InkblotAction")
func post(_ object: Any) { NotificationCenter.default.post(name: actionName, object: object) }
enum Action: String {
  case new = "새로운 메모"
  case folder = "새로운 폴더…"
  case smart = "새로운 스마트 폴더…"
  case duplicate = "메모 복제"
  case pin = "고정 전환"
  case load = "Markdown 또는 HTML 가져오기…"
  case html = "HTML 내보내기…"
  case portable = "호환 Markdown 내보내기…"
  case export = "Markdown 내보내기…"
  case attach = "첨부 파일 추가…"
  case search, mode
  case save = "저장"
  static let file: [Action] = [
    .new, .folder, .smart, .duplicate, .pin, .attach, .load, .export, .html, .portable, .save,
  ]
}
enum Mode: String, CaseIterable {
  case rich = "편집"
  case source = "원문"
  case split = "나란히"
  case preview = "미리보기"
}

@MainActor final class Workspace: NSObject {
  let store: Store
  let controller = TextController()
  let locks = FolderLocks(Session.preferences)
  let window: NSWindow
  let shell = MainSplit()
  let syncStatus = SyncStatus()
  var settingsWindow: NSWindow?
  var syncClient: SyncClient?
  var syncState: SyncClient.State?
  var syncedRevision: UInt64?
  var subscriptions = Set<AnyCancellable>()
  var visibleRows = 80 { didSet { if oldValue != visibleRows { invalidate() } } }
  var collapsed = Set<UUID>() { didSet { invalidate() } }
  var exporting: Note? { didSet { invalidate() } }
  var media: MediaTarget? { didSet { invalidate() } }
  var scope: Scope? = .all {
    didSet {
      if scope != oldValue {
        locks.restrict(to: scope, in: db)
        batch = []
        visibleRows = 80
        query = ""
        if case .folder(let id) = scope { collapsed.subtract(db.ancestors(id).map { $0.id }) }
        invalidate()
      }
    }
  }
  var batch = Set<UUID>() { didSet { if oldValue != batch { invalidate() } } }
  var selection: UUID? {
    didSet {
      if oldValue != selection {
        if let selection, !batch.contains(selection) { batch = [] }
        mode = .rich
        invalidate()
      }
    }
  }
  var query = "" {
    didSet {
      if query != oldValue {
        batch = []
        visibleRows = 80
        invalidate()
      }
    }
  }
  private var hits: [UUID] = []
  private var completedSearch: SearchRequest?
  private var pendingSearch: SearchRequest?
  private var searchTask: Task<Void, Never>?
  private var scheduled = false
  var message = "" { didSet { if !message.isEmpty { invalidate() } } }
  var mode = Mode.rich { didSet { if oldValue != mode { invalidate() } } }
  var size: Double {
    didSet {
      Session.preferences.set(size, forKey: "size")
      invalidate()
    }
  }
  var gallery: Bool {
    didSet {
      batch = []
      Session.preferences.set(gallery, forKey: "gallery")
      invalidate()
    }
  }
  var alphabetical: Bool {
    didSet {
      Session.preferences.set(alphabetical, forKey: "alphabetical")
      invalidate()
    }
  }
  init(_ store: Store, _ window: NSWindow) {
    self.store = store
    self.window = window
    size = Session.preferences.object(forKey: "size") as? Double ?? 15
    gallery = Session.preferences.bool(forKey: "gallery")
    alphabetical = Session.preferences.bool(forKey: "alphabetical")
  }
  func start() {
    store.objectWillChange.sink { [weak self] _ in self?.invalidate() }.store(in: &subscriptions)
    controller.$embedRequest.sink { [weak self] _ in self?.invalidate() }.store(in: &subscriptions)
    NotificationCenter.default.addObserver(
      self, selector: #selector(command(_:)), name: actionName, object: nil)
    for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                 NSWorkspace.sessionDidResignActiveNotification] {
      NSWorkspace.shared.notificationCenter.addObserver(
        self, selector: #selector(lockSession(_:)), name: name, object: nil)
    }
    DistributedNotificationCenter.default().addObserver(
      self, selector: #selector(lockSession(_:)), name: Notification.Name("com.apple.screenIsLocked"),
      object: nil, suspensionBehavior: .deliverImmediately)
    shell.install(self)
    selectFirst()
    refresh()
    Session.verifyReload(store)
    #if DEBUG
      Task { await regression() }
    #endif
  }
  @objc private func lockSession(_ notification: Notification) {
    closeFolders()
  }
  @objc func command(_ n: Notification) {
    if let target = n.object as? UUID {
      if let note = db.notes.first(where: { $0.id == target && $0.deleted == nil }) {
        guard enterFolder(note.folder) else { return }
        query = ""
        scope = locks.path(note.folder, in: db).isEmpty ? .all : .folder(note.folder)
        selection = target
      } else {
        message = "연결된 메모를 찾을 수 없습니다."
      }
    }
    if let style = n.object as? Style { format(style) }
    if let action = n.object as? Action { perform(action) }

  }
  func invalidate() {
    guard !scheduled else { return }
    scheduled = true
    DispatchQueue.main.async { [weak self] in self?.refresh() }
  }
  func refresh() {
    scheduled = false
    locks.restrict(to: scope, in: db)
    if case .folder(let id) = scope, closed(id) { scope = .all }
    if let active = scope?.selectedTags, !active.isEmpty, !active.isSubset(of: Set(listings.tags)) {
      scope = .all
    }
    if pendingSearch != searchRequest {
      if completedSearch?.accessRevision != searchRequest?.accessRevision { hits = [] }
      pendingSearch = searchRequest
      searchTask?.cancel()
      if searchRequest == nil {
        hits = []
        completedSearch = nil
      } else {
        searchTask = Task { await runSearch() }
      }
    }
    if searchRequest == nil && !results.contains(where: { $0.id == selection }) { selectFirst() }
    shell.update(self)
    if !message.isEmpty && window.attachedSheet == nil {
      let a = NSAlert()
      a.messageText = message
      message = ""
      a.beginSheetModal(for: window)
    }
  }
  var searchRequest: SearchRequest? {
    guard query.contains(where: { !$0.isWhitespace }) else { return nil }
    return SearchRequest(
      query: query, trash: scope == .trash, alphabetical: alphabetical, revision: store.revision,
      accessRevision: locks.revision)
  }

  @MainActor func runSearch() async {
    guard let request = searchRequest else {
      hits = []
      completedSearch = nil
      return
    }
    do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
    let notes = visibleLibrary.notes
    let file = store.url
    let indexed = !store.dirty && file.pathExtension == "db"
      && FileManager.default.fileExists(atPath: file.path)
    guard let found = await DocumentWork.run({
      let ids = indexed ? (try? searchNotes(path: file.path, query: request.query)) ?? [] : []
      return request.matches(notes, indexed: Set(ids.compactMap(UUID.init(uuidString:))))
    }),
      !Task.isCancelled, request == searchRequest
    else { return }
    let changed = completedSearch?.query != request.query
    hits = found
    completedSearch = request
    invalidate()
    if changed && !found.contains(where: { $0 == selection }) { selection = found.first }
  }
  var db: Library { store.db }
  var current: Note? { visibleLibrary.notes.first { $0.id == selection } }
  var results: [Note] {
    if let request = searchRequest {
      return listings.matching(hits, trash: request.trash)
    }
    return listings.results(scope ?? .all, query: "", alphabetical: alphabetical)
  }
  var destination: UUID {
    if case .folder(let id) = scope, db.folders.contains(where: { $0.id == id }) { return id }
    return db.folders[0].id
  }
  func selectFirst() { selection = results.first?.id }
  // Update both panes in one update when the sidebar changes.
  var sidebarSelection: ValueLink<Scope?> {
    ValueLink(
      get: { [self] in scope },
      set: { [self] next in
        guard next != scope else { return }
        if case .folder(let id) = next, !enterFolder(id) {
          invalidate()
          return
        }
        query = ""
        scope = next
        let matches = listings.results(next ?? .all, query: "", alphabetical: alphabetical)
        if !matches.contains(where: { $0.id == selection }) { selection = matches.first?.id }
      })
  }
  func group(_ n: Note) -> String {
    if n.deleted == nil && n.pinned { return "고정됨" }
    if alphabetical { return "메모" }
    let c = Calendar.current
    let date = n.deleted ?? n.updated
    if c.isDateInToday(date) { return "오늘" }
    if c.isDateInYesterday(date) { return "어제" }
    let days =
      c.dateComponents([.day], from: c.startOfDay(for: date), to: c.startOfDay(for: Date())).day
      ?? 0
    if days < 7 { return "지난 7일" }
    if days < 30 { return "지난 30일" }
    return date.formatted(.dateTime.year().month(.wide))
  }

  func listing() -> NativeNoteList {
    let notes = results
    let limit =
      gallery ? notes.count : max(visibleRows, (notes.firstIndex { $0.id == selection } ?? 0) + 1)
    let displayed = notes.prefix(limit)
    // Any of the final rows may be the first one reached by a scrollbar jump.
    let nextPage = displayed.count < notes.count ? Set(displayed.suffix(12).map(\.id)) : []
    func revealMore(_ id: UUID) {
      guard nextPage.contains(id), visibleRows <= limit else { return }
      visibleRows = limit + 80
    }
    let sections = listings.sections(
      for: displayed, cache: searchRequest == nil, group: group)

    return NativeNoteList(
      workspace: self, sections: sections, showFolder: scope == .all || !query.isEmpty,
      reveal: revealMore)
  }
}
