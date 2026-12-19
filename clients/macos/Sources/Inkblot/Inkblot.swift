import SwiftUI
import UniformTypeIdentifiers

@MainActor class Delegate: NSObject, NSApplicationDelegate {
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
@main struct Inkblot: App {
  @StateObject private var updates = Updates.shared
  @NSApplicationDelegateAdaptor(Delegate.self) var delegate
  @State private var store: Store?
  var body: some Scene {
    Window("Inkblot", id: "main") {
      Group {
        if let store {
          Workspace(store: store)
            .onReceive(
              NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            ) { _ in
              store.save()
            }
        } else {
          ProgressView("메모 불러오는 중…")
            .task {
              let root =
                Session.demo ?? URL.applicationSupportDirectory.appending(path: "InkblotNative")
              let loaded = await Store.open(root.appending(path: "Library.json"))
              guard !Task.isCancelled, store == nil else { return }
              Session.seed(loaded)
              Delegate.store = loaded
              store = loaded
              updates.start()
            }
        }
      }.defaultAppStorage(Session.preferences).frame(minWidth: 850, minHeight: 500)
    }.defaultSize(width: 1160, height: 740)
      .commands {
        CommandGroup(after: .appInfo) {
          Button(updates.busy ? "업데이트 확인 중…" : updates.status) { updates.check(manual: true) }
            .disabled(updates.busy || Session.demo != nil)
          Toggle("자동 다운로드 및 종료 시 설치", isOn: $updates.automatic)
            .disabled(updates.busy || Session.demo != nil)
        }
        CommandGroup(replacing: .newItem) {
          ForEach(Action.file, id: \.self) { item in item.button }
        }
        CommandMenu("포맷") {
          ForEach(Style.allCases, id: \.self) { style in
            Button(style.rawValue) { post(style) }.keyboardShortcut(style.shortcut)
          }
        }
        CommandGroup(after: .toolbar) {
          Button("검색") { post(Action.search) }.keyboardShortcut(
            "f", modifiers: [.command, .option])
          Button("Markdown 보기 전환") { post(Action.mode) }.keyboardShortcut(
            "p", modifiers: [.command, .shift])
        }
      }
  }
}
let actionName = Notification.Name("InkblotAction")
func post(_ object: Any) { NotificationCenter.default.post(name: actionName, object: object) }
extension Style {
  var shortcut: KeyboardShortcut? {
    switch self {
    case .bold: .init("b")
    case .italic: .init("i")
    case .underline: .init("u")
    case .task: .init("l", modifiers: [.command, .shift])
    case .table: .init("t", modifiers: [.command, .option])
    default: nil
    }
  }
}
enum Action: String {
  case new = "새로운 메모"
  case folder = "새로운 폴더…"
  case smart = "새로운 스마트 폴더…"
  case duplicate = "메모 복제"
  case pin = "고정 전환"
  case load = "Markdown 가져오기…"
  case portable = "호환 Markdown 내보내기…"
  case export = "Markdown 내보내기…"
  case attach = "첨부 파일 추가…"
  case search, mode
  case save = "저장"
  static let file: [Action] = [
    .new, .folder, .smart, .duplicate, .pin, .attach, .load, .export, .portable, .save,
  ]
  var shortcut: KeyboardShortcut? {
    switch self {
    case .new: .init("n")
    case .folder: .init("n", modifiers: [.command, .shift])
    case .duplicate: .init("d")
    case .save: .init("s")
    default: nil
    }
  }
  var button: some View { Button(rawValue) { post(self) }.keyboardShortcut(shortcut) }
}
enum Mode: String, CaseIterable {
  case rich = "편집"
  case source = "원문"
  case split = "나란히"
  case preview = "미리보기"
}
struct Workspace: View {
  @ObservedObject var store: Store
  @StateObject var controller = TextController()
  @State private var visibleRows = 80
  @State var collapsed = Set<UUID>()
  @State var exporting: Note?
  @State var media: MediaTarget?
  @State var scope: Scope? = .all
  @State var selection: UUID?
  @State var query = ""
  @State private var hits: [UUID] = []
  @State private var completedSearch: SearchRequest?
  var searchRequest: SearchRequest? {
    guard query.contains(where: { !$0.isWhitespace }) else { return nil }
    return SearchRequest(
      query: query, trash: scope == .trash, alphabetical: alphabetical, revision: store.revision)
  }

  @MainActor func runSearch() async {
    guard let request = searchRequest else {
      hits = []
      completedSearch = nil
      return
    }
    do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
    let notes = db.notes
    guard let found = await DocumentWork.run({ request.matches(notes) }),
      !Task.isCancelled, request == searchRequest
    else { return }
    let changed = completedSearch?.query != request.query
    hits = found
    completedSearch = request
    if changed && !found.contains(where: { $0 == selection }) { selection = found.first }
  }
  @State var searching = false
  @State var showFormat = false
  @State var message = ""
  @State var visibility: NavigationSplitViewVisibility = .all
  @State var mode = Mode.rich
  @AppStorage("size") var size = 15.0
  @AppStorage("gallery") var gallery = false
  @AppStorage("alphabetical") var alphabetical = false
  var db: Library { store.db }
  var current: Note? { db.notes.first { $0.id == selection } }
  var results: [Note] {
    if let request = searchRequest {
      return store.listings.matching(hits, trash: request.trash)
    }
    return store.listings.results(scope ?? .all, query: "", alphabetical: alphabetical)
  }
  var destination: UUID {
    if case .folder(let id) = scope, db.folders.contains(where: { $0.id == id }) { return id }
    return db.folders[0].id
  }
  var body: some View {
    Group {
      if store.loaded {
        NavigationSplitView(columnVisibility: $visibility) {
          sidebar.navigationSplitViewColumnWidth(min: 160, ideal: 200, max: 350)
        } content: {
          listing.navigationSplitViewColumnWidth(min: 215, ideal: 270, max: 500)
        } detail: {
          detail.frame(minWidth: 380).toolbar { tools }
        }.navigationTitle(Session.demo == nil ? "" : "임시 보관함").tint(.orange)
          .searchable(text: $query, isPresented: $searching, placement: .toolbar, prompt: "검색")
          .onAppear {
            selectFirst()
            Session.verifyReload(store)
          }
          #if DEBUG
            .task { await regression() }
          #endif
          .onChange(of: selection) { _, _ in
            mode = .rich
            showFormat = false
          }
          .onChange(of: scope) { _, _ in
            visibleRows = 80
            query = ""
            if !results.contains(where: { $0.id == selection }) { selectFirst() }
          }
          .task(id: searchRequest) { await runSearch() }
          .onChange(of: query) { _, _ in
            visibleRows = 80
            if searchRequest == nil && !results.contains(where: { $0.id == selection }) {
              selectFirst()
            }
          }
          .sheet(item: $controller.embedRequest) { request in
            EmbedPanel(
              request: request, draft: request.item,
              pages: db.notes.filter { $0.deleted == nil && $0.id != selection },
              createPage: { try insertPage($0, request: request) })
          }
          .sheet(item: $exporting) { ExportSheet(note: $0) }
          .sheet(item: $media) { target in mediaPanel(target) }
          .onReceive(NotificationCenter.default.publisher(for: actionName)) { n in
            if let target = n.object as? UUID {
              if db.notes.contains(where: { $0.id == target && $0.deleted == nil }) {
                query = ""
                scope = .all
                selection = target
              } else {
                message = "연결된 메모를 찾을 수 없습니다."
              }
            }
            if let style = n.object as? Style { format(style) }
            if let action = n.object as? Action { perform(action) }
          }
          .safeAreaInset(edge: .bottom) {
            if !store.error.isEmpty {
              HStack {
                Text(store.error)
                Button("다시 저장") { store.save() }
              }.padding().foregroundStyle(.red)
            }
          }
          .alert(
            "Inkblot",
            isPresented: Binding(get: { !message.isEmpty }, set: { if !$0 { message = "" } })
          ) {
            Button("확인") { message = "" }
          } message: {
            Text(message)
          }
      } else {
        ContentUnavailableView(
          "보관함 오류", systemImage: "exclamationmark.triangle",
          description: Text(store.error + "\n" + store.url.path))
      }
    }
  }
  func selectFirst() { selection = results.first?.id }
  // Update both panes in one SwiftUI transaction when the sidebar changes.
  var sidebarSelection: Binding<Scope?> {
    Binding(
      get: { scope },
      set: { next in
        guard next != scope else { return }
        let matches = store.listings.results(next ?? .all, query: "", alphabetical: alphabetical)
        query = ""
        scope = next
        if !matches.contains(where: { $0.id == selection }) { selection = matches.first?.id }
      })
  }
  var sidebar: some View {
    List(selection: sidebarSelection) {
      Section(Session.demo == nil ? "나의 Mac" : "임시 보관함 · 테스트 전용") {
        folderRow("모든 메모", "folder", .all)
        ForEach(db.descendantsList(hidden: collapsed)) { f in folderItem(f) }
        ForEach(db.smart) { f in
          folderRow(f.name, "folder.badge.gearshape", .smart(f.id)).contextMenu {
            Button("스마트 폴더 편집…") { folderDialog(smart: true, rule: f) }
            Button("스마트 폴더 삭제") {
              store.db.smart.removeAll { $0.id == f.id }
              scope = .all
            }
          }
        }
        folderRow("최근 삭제된 항목", "trash", .trash)
      }
      let tags = store.listings.tags
      if !tags.isEmpty {
        Section("태그") {
          ForEach(tags, id: \.self) { tag in Label(tag, systemImage: "number").tag(Scope.tag(tag)) }
        }
      }
    }.listStyle(.sidebar)
      .contextMenu(forSelectionType: Scope.self) { keys in
        if case .folder(let id) = keys.first, let folder = db.folders.first(where: { $0.id == id })
        {
          folderActions(folder)
        }
      }
      .toolbar {
        ToolbarItem {
          Button("새로운 폴더", systemImage: "folder.badge.plus") { folderDialog() }.help("새로운 폴더")
        }
      }
  }
  func folderRow(_ name: String, _ image: String, _ key: Scope) -> some View {
    Label(name, systemImage: image).badge(store.listings.count(key)).tag(key)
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
  private struct ListIdentity: Hashable {
    let trash: Bool
    let searching: Bool
  }
  var listing: some View {
    let notes = results
    let limit = max(visibleRows, (notes.firstIndex { $0.id == selection } ?? 0) + 1)
    let displayed = notes.prefix(limit)
    // Any of the final rows may be the first one reached by a scrollbar jump.
    let nextPage = displayed.count < notes.count ? Set(displayed.suffix(12).map(\.id)) : []
    func revealMore(_ id: UUID) {
      guard nextPage.contains(id), visibleRows <= limit else { return }
      visibleRows = limit + 80
    }
    let sections = store.listings.sections(
      for: displayed, cache: searchRequest == nil, group: group)
    return Group {
      if gallery {
        ScrollView {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 115))], spacing: 12) {
            ForEach(sections, id: \.name) { section in
              Section(header: Text(section.name).font(.headline)) {
                ForEach(section.notes) { n in
                  card(n).padding(9).frame(
                    maxWidth: .infinity, minHeight: 105, alignment: .topLeading
                  )
                  .background(
                    selection == n.id ? Color.yellow.opacity(0.32) : Color.secondary.opacity(0.09),
                    in: RoundedRectangle(cornerRadius: 10)
                  )
                  .onAppear { revealMore(n.id) }
                  .onTapGesture { selection = n.id }.contextMenu { actions(n) }
                }
              }
            }
          }.padding()
        }
      } else {
        List(selection: $selection) {
          ForEach(sections, id: \.name) { section in
            Section(section.name) {
              ForEach(section.notes) { n in
                card(n).tag(n.id).draggable(n.id.uuidString)
                  .onAppear { revealMore(n.id) }
              }
            }
          }
          // Restoration can move the same selected ID across sections during an AppKit selection callback.
          // Isolate search and Trash transitions, but keep the same table for folder changes.
        }.id(ListIdentity(trash: scope == .trash, searching: searchRequest != nil)).listStyle(
          .inset
        )
        .contextMenu(forSelectionType: UUID.self) { ids in
          if let id = ids.first, let note = db.notes.first(where: { $0.id == id }) { actions(note) }
        }.onDeleteCommand {
          if let current { delete(current) }
        }
      }
    }.overlay {
      if let request = searchRequest, completedSearch?.query != request.query {
        ProgressView().controlSize(.small)
      } else if notes.isEmpty {
        Text(query.isEmpty ? "메모 없음" : "검색 결과 없음").foregroundStyle(.secondary)
      }
    }
    .safeAreaInset(edge: .bottom) {
      Text("메모 \(notes.count)개").font(.caption).foregroundStyle(.secondary).padding(6)
    }
    .toolbar {
      ToolbarItem {
        Button(gallery ? "목록" : "갤러리", systemImage: gallery ? "list.bullet" : "square.grid.2x2") {
          gallery.toggle()
        }
      }
      ToolbarItem {
        Button("삭제", systemImage: "trash") { if let current { delete(current) } }.disabled(
          current == nil)
      }
      ToolbarItem {
        Button("새로운 메모", systemImage: "square.and.pencil") { create() }.help("새로운 메모 (⌘N)")
      }
    }
  }
  func card(_ n: Note) -> some View {
    NoteCard(
      n: n, gallery: gallery,
      folder: scope == .all || !query.isEmpty
        ? (db.folders.first { $0.id == n.folder }?.name ?? "") : nil,
      index: store.listings)
      .task(id: n.id) {
        if n.canEdit && n.id != selection { await controller.cache.warm(n.body) }
      }
  }
}

private struct NoteCard: View {
  let n: Note
  let gallery: Bool
  let folder: String?
  let index: NoteListIndex

  var body: some View {
    let lines = index.lines(for: n)
    let snippet = lines.dropFirst().joined(separator: " ")
    return VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(lines.first ?? "새로운 메모").font(.headline).lineLimit(1)
        Spacer(minLength: 2)
        if n.status == .published {
          Label("게시됨", systemImage: n.status.icon).font(.caption2.weight(.medium)).foregroundStyle(
            .green
          ).fixedSize()
        } else {
          Image(systemName: n.status.icon).font(.caption2).foregroundStyle(.secondary).help(
            n.status.title
          ).accessibilityLabel(n.status.title)
        }
        if !n.attachments.isEmpty { Image(systemName: "paperclip") }
      }
      HStack(spacing: 6) {
        let date = n.deleted ?? n.updated
        Text(date, style: Calendar.current.isDateInToday(date) ? .time : .date).fixedSize()
        if !gallery {
          Text(snippet.isEmpty ? "추가 텍스트 없음" : snippet).foregroundStyle(.secondary).lineLimit(1)
        }
      }.font(.callout)
      if gallery { Text(snippet).font(.caption).lineLimit(3).foregroundStyle(.secondary) }
      if let folder {
        Label(folder, systemImage: "folder").font(
          .caption
        ).foregroundStyle(.secondary)
      }
    }.padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).contentShape(
      Rectangle())
  }
}
