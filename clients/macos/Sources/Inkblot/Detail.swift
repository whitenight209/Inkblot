import SwiftUI
import UniformTypeIdentifiers

extension Workspace {
  @ViewBuilder var detail: some View {
    if let n = current {
      let text = bodyBinding(n)
      VStack(spacing: 0) {
        if n.deleted != nil {
          HStack {
            Text("최근 삭제된 항목")
            Spacer()
            Button("복구") { restore(n) }
          }.padding(10).background(.bar)
        }
        publicationBar(n)
        if !n.attachments.isEmpty {
          ScrollView(.horizontal) {
            HStack {
              ForEach(n.attachments) { a in
                Button {
                  if NSImage(data: a.data) != nil {
                    media = MediaTarget(note: n.id, file: a)
                  } else {
                    saveAttachment(a)
                  }
                } label: {
                  Label(a.name, systemImage: "paperclip")
                }
                .help("이미지 보기 또는 파일 저장")
                .contextMenu {
                  Button("다른 이름으로 저장…") { saveAttachment(a) }
                  if n.canEdit {
                    Button("첨부 파일 삭제…") {
                      if confirm("첨부 파일을 삭제하겠습니까?", a.name) {
                        store.editContent(n.id) { $0.attachments.removeAll { $0.id == a.id } }
                      }
                    }
                  }
                }
              }
            }.padding(.horizontal)
          }.padding(.bottom, 8)
        }
        if n.canEdit {
          NotePanes(text: text, controller: controller, size: size, mode: mode, locked: false).id(
            n.id)
        } else {
          Preview(text: .constant(n.body), size: size, locked: true).id(n.id)
        }
        HStack(spacing: 10) {
          NoteLength(source: n.body, saving: store.dirty).id(n.id).font(.caption).foregroundStyle(
            .secondary)
          if mode == .rich && n.canEdit {
            ViewThatFits {
              Text("빈 줄에서 / 입력").font(.caption).foregroundStyle(.tertiary)
              EmptyView()
            }
          }
          Spacer()
          if n.canEdit {
            Picker("Markdown", selection: $mode) {
              ForEach(Mode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
            }.labelsHidden().pickerStyle(.segmented).fixedSize().controlSize(.small)
          } else {
            Label("읽기 전용", systemImage: "eye").font(.caption).foregroundStyle(.secondary)
          }
        }.padding(.horizontal, 18).padding(.vertical, 8)
      }.background(Color(nsColor: .textBackgroundColor))
    } else {
      ContentUnavailableView {
        Label("선택한 메모 없음", systemImage: "note.text")
      } actions: {
        Button("새로운 메모") { create() }
      }
    }
  }
  var editable: Bool { current?.canEdit == true }
  @ToolbarContentBuilder var tools: some ToolbarContent {
    ToolbarItemGroup {
      Button {
        showFormat.toggle()
      } label: {
        Text("Aa").font(.system(size: 17, weight: .medium))
      }
      .help("포맷").disabled(!editable)
      .popover(isPresented: $showFormat) { palette }
      Button("체크리스트", systemImage: "checklist") { format(.task) }.disabled(!editable).help("체크리스트")
      Menu {
        ForEach(InsertKind.allCases, id: \.self) { kind in
          Button(kind.rawValue, systemImage: kind.symbol) { insertEmbed(kind) }
        }
      } label: {
        Label("삽입", systemImage: "plus.circle")
      }.menuIndicator(.hidden).disabled(!editable).help("복합 표, 링크 또는 미디어 삽입")
      Button("표", systemImage: "tablecells") { format(.table) }.disabled(!editable).help("표")
      Menu {
        Button("파일 첨부…", systemImage: "paperclip") { perform(.attach) }
        Button("손글씨 및 스케치…", systemImage: "pencil.tip") {
          if let current { media = MediaTarget(note: current.id) }
        }
      } label: {
        Label("첨부", systemImage: "paperclip")
      }.disabled(!editable).menuIndicator(.hidden).help("파일 첨부 및 스케치")
    }
    ToolbarItem {
      ShareLink(item: current?.body ?? "") { Label("공유", systemImage: "square.and.arrow.up") }
        .disabled(!editable).help("본문 공유")
    }
    ToolbarItem {
      Menu {
        if let n = current {
          actions(n)
          Divider()
        }
        Button("Markdown 가져오기…") { perform(.load) }
        Toggle("제목순 정렬", isOn: $alphabetical)
        Menu("텍스트 크기") {
          ForEach([13, 15, 17, 19, 22], id: \.self) { value in
            Button("\(value) pt") { size = Double(value) }
          }
        }
      } label: {
        Label("더 보기", systemImage: "ellipsis.circle")
      }.menuIndicator(.hidden)
    }
  }
  var palette: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        ForEach([Style.bold, .italic, .underline, .strike, .highlight], id: \.self) { style in
          Button {
            format(style)
          } label: {
            Image(
              systemName: [
                Style.bold: "bold", .italic: "italic", .underline: "underline",
                .strike: "strikethrough", .highlight: "highlighter",
              ][style]!
            ).frame(width: 22, height: 22)
          }.tint((controller.view as? RichView)?.active(style) == true ? Color.orange : nil)
            .help(style.rawValue).accessibilityLabel(style.rawValue)
        }
      }
      Divider()
      ForEach([Style.title, .heading, .sub, .plain, .code], id: \.self) { style in
        Button {
          format(style)
        } label: {
          Text(style.rawValue).font(
            [
              Style.title: Font.title.bold(), .heading: .title2.bold(), .sub: .headline,
              .code: .body.monospaced(),
            ][style] ?? .body
          )
          .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
      Divider()
      ForEach([Style.bullet, .dash, .number, .quote], id: \.self) { style in
        Button {
          format(style)
        } label: {
          Label(
            style.rawValue,
            systemImage: [
              Style.bullet: "list.bullet", .dash: "list.dash", .number: "list.number",
              .quote: "text.quote",
            ][style]!
          )
          .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
    }.frame(width: 238).padding(15)
  }
  @ViewBuilder func actions(_ n: Note) -> some View {
    if n.deleted == nil {
      Button(n.pinned ? "고정 해제" : "메모 고정", systemImage: n.pinned ? "pin.slash" : "pin") {
        organize(n.id) { $0.pinned.toggle() }
      }
      Menu("다음으로 이동") {
        ForEach(db.descendantsList()) { f in
          Button(db.path(f)) { move(n.id, to: f.id) }.disabled(f.id == n.folder)
        }
      }
      Button("메모 복제", systemImage: "plus.square.on.square") { duplicate(n) }
      if n.canEdit {
        Button("모두 체크 해제") {
          store.editContent(n.id) { note in
            var lines = note.body.components(separatedBy: "\n")
            for block in Block.parse(note.body) where block.kind == .text {
              lines[block.id] = lines[block.id].replacingOccurrences(
                of: #"^(\s*[-*+] )\[[xX]\]"#, with: "$1[ ]", options: .regularExpression)
            }
            note.body = lines.joined(separator: "\n")
            note.updated = Date()
          }
        }
      }
    } else {
      Button("복구") { restore(n) }
    }
    Button(Action.portable.rawValue) { exporting = n }
    Button("Markdown 내보내기…") { export(n) }
    Button(n.deleted == nil ? "메모 삭제" : "영구 삭제…", systemImage: "trash", role: .destructive) {
      delete(n)
    }
  }
  func edit(_ id: UUID, change: (inout Note) -> Void) {
    store.editContent(id, change: change)
  }
  private func organize(_ id: UUID, _ change: (inout Note) -> Void) {
    if let i = store.db.notes.firstIndex(where: { $0.id == id }) { change(&store.db.notes[i]) }
  }
  func insertEmbed(_ kind: InsertKind) {
    guard editable else { return }
    mode = .rich
    let id = selection
    DispatchQueue.main.async {
      if editable && selection == id { (controller.view as? RichView)?.insertBlock(kind) }
    }
  }
  func format(_ style: Style) {
    guard editable else { return }
    showFormat = false
    if style == .link {
      insertEmbed(.link)
      return
    }
    if style == .table && mode != .rich { mode = .split } else if mode == .preview { mode = .rich }
    let id = selection
    DispatchQueue.main.async { if editable && selection == id { controller.apply(style) } }
  }
  func create(body: String = "", attachments: [Attachment] = [], folder: UUID? = nil) {
    var n = Note(folder: folder ?? destination, body: body, attachments: attachments)
    if case .tag(let tag) = scope, body.isEmpty { n.body = "\n\n#" + tag }
    if case .smart = scope { scope = .all }
    if case .tag = scope, !body.isEmpty { scope = .all }
    if scope == .trash { scope = .all }
    query = ""
    searching = false
    store.db.notes.append(n)
    selection = n.id
    if mode == .preview { mode = .rich }
    DispatchQueue.main.async { controller.focus() }
  }
  func duplicate(_ n: Note) {
    scope = .folder(n.folder)
    create(body: n.body, attachments: n.attachments, folder: n.folder)
  }
  func move(_ id: UUID, to folder: UUID) {
    organize(id) {
      $0.folder = folder
      $0.deleted = nil
    }
    if selection == id && !results.contains(where: { $0.id == id }) { selectFirst() }
  }
  func delete(_ n: Note) {
    if n.deleted == nil {
      organize(n.id) { $0.deleted = Date() }
    } else if confirm("이 메모를 영구 삭제하겠습니까?", "삭제한 메모는 복구할 수 없습니다.") {
      store.db.notes.removeAll { $0.id == n.id }
    }
    if n.id == selection { selectFirst() }
  }
  func restore(_ n: Note) {
    organize(n.id) { $0.deleted = nil }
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
  func folderDialog(
    folder: Folder? = nil, smart: Bool = false, rule: Smart? = nil, parent: UUID? = nil
  ) {
    let a = NSAlert()
    a.messageText = smart ? "스마트 폴더" : folder == nil ? "새로운 폴더" : "이름 변경"
    let name = NSTextField(string: folder?.name ?? rule?.name ?? "")
    name.placeholderString = "이름"
    let filter = NSTextField(string: rule?.query ?? "")
    filter.placeholderString = "단어 또는 #태그 (선택 사항)"
    // NSAlert sizes its accessory by frame. Do not derive the field width from empty text.
    let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: smart ? 278 : 36))
    let fields: [NSTextField] = smart ? [name, filter] : [name]
    for index in fields.indices {
      let field = fields[index]
      field.frame = NSRect(
        x: 4, y: container.bounds.height - 32 - CGFloat(index) * 38, width: 292, height: 28)
      field.autoresizingMask = [.width]
      field.font = .systemFont(ofSize: 14)
      field.isEditable = true
      field.isSelectable = true
      field.usesSingleLineMode = true
      field.bezelStyle = .roundedBezel
      container.addSubview(field)
    }
    var choices: [NSButton] = []
    let logic = NSPopUpButton(frame: NSRect(x: 4, y: 169, width: 292, height: 26))
    if smart {
      logic.addItems(withTitles: ["다음 조건 모두 충족", "다음 조건 중 하나 이상 충족"])
      logic.selectItem(at: rule?.any == true ? 1 : 0)
      container.addSubview(logic)
      for (i, c) in Criterion.allCases.enumerated() {
        let button = NSButton(checkboxWithTitle: c.rawValue, target: nil, action: nil)
        button.frame = NSRect(x: 4 + (i % 2) * 148, y: 136 - (i / 2) * 31, width: 148, height: 26)
        button.state = rule?.conditions?.contains(c) == true ? .on : .off
        container.addSubview(button)
        choices.append(button)
      }
    }
    a.accessoryView = container
    a.addButton(withTitle: "확인")
    a.addButton(withTitle: "취소")
    a.layout()
    a.window.initialFirstResponder = name
    a.window.makeFirstResponder(name)
    name.selectText(nil)
    #if DEBUG
      if isRegression { measureDialog(a, name) }
    #endif
    guard a.runModal() == .alertFirstButtonReturn else { return }
    let title = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let terms = filter.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let selected = zip(Criterion.allCases, choices).compactMap { $1.state == .on ? $0 : nil }
    guard !title.isEmpty, !smart || !terms.isEmpty || !selected.isEmpty,
      !db.folders.contains(where: { $0.name == title && $0.id != folder?.id }),
      !db.smart.contains(where: { $0.name == title && $0.id != rule?.id })
    else {
      message = "중복되지 않는 이름과 필요한 조건을 입력하세요."
      return
    }
    if smart {
      let f = Smart(
        id: rule?.id ?? UUID(), name: title, query: terms, conditions: selected,
        any: logic.indexOfSelectedItem == 1)
      store.db.smart.removeAll { $0.id == f.id }
      store.db.smart.append(f)
      scope = .smart(f.id)
    } else if let folder, let i = db.folders.firstIndex(of: folder) {
      store.db.folders[i].name = title
    } else {
      let f = Folder(name: title, parent: parent)
      if let parent { collapsed.remove(parent) }
      store.db.folders.append(f)
      scope = .folder(f.id)
    }
    query = ""
    selectFirst()
  }
  func perform(_ action: Action) {
    switch action {
    case .new: create()
    case .folder: folderDialog()
    case .smart: folderDialog(smart: true)
    case .duplicate: if let current, current.deleted == nil { duplicate(current) }
    case .pin:
      if let current, current.deleted == nil { organize(current.id) { $0.pinned.toggle() } }
    case .save: store.save()
    case .search: searching = true
    case .mode:
      guard editable else { return }
      mode = mode == .rich ? .source : mode == .source ? .split : mode == .split ? .preview : .rich
    case .portable: exporting = current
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
          UTType(filenameExtension: "md") ?? .text, .plainText,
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
            create(
              body: try String(contentsOf: url, encoding: .utf8).replacingOccurrences(
                of: "\r\n", with: "\n"))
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

struct NotePanes: View {
  @Binding var text: String
  let controller: TextController
  let size: CGFloat
  let mode: Mode
  let locked: Bool
  @State private var editingTable: Block?
  @State private var showSourceHint = false
  @State private var fraction: CGFloat = 0.5
  @State private var dragOrigin: CGFloat?
  static func leftWidth(total: CGFloat, fraction: CGFloat) -> CGFloat {
    let available = max(0, total - 1)
    let minimum = min(240, available / 2)
    return min(available - minimum, max(minimum, available * fraction))
  }
  var body: some View {
    GeometryReader { geo in
      let total = geo.size.width
      let left = Self.leftWidth(total: total, fraction: fraction)
      HStack(spacing: 0) {
        if mode == .rich {
          RichEditor(
            text: $text, controller: controller, size: size, table: { editingTable = $0 },
            unsupported: { showSourceHint = true }
          )
          .frame(width: total)
          .sheet(item: $editingTable) { block in
            let lines = text.components(separatedBy: "\n")
            let separator = lines.indices.contains(block.id + 1) ? lines[block.id + 1] : ""
            let tableText = Binding<String>(
              get: { text },
              set: { newText in
                if let v = controller.view as? RichView {
                  v.commit(newText, v.selectedRange())
                } else {
                  text = newText
                }
              })
            TableEditor(
              text: tableText, block: block, table: MarkdownTable(block, separator: separator))
          }
          .alert("원문에서 편집해 주세요", isPresented: $showSourceHint) {
            Button("확인") {}
          } message: {
            Text("표는 클릭해서 편집할 수 있습니다. 복잡한 구문이나 표를 포함한 선택 영역은 원문 모드에서 변경할 수 있습니다.")
          }
        } else if mode != .preview {
          Editor(text: $text, controller: controller, size: size)
            .frame(width: mode == .split ? left : total)
        }
        if mode == .split {
          Divider().frame(width: 1).overlay {
            Color.clear.frame(width: 9).contentShape(Rectangle())
              .onHover { inside in
                if inside { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() }
              }
              .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                  .onChanged { event in
                    let origin = dragOrigin ?? left
                    dragOrigin = origin
                    fraction =
                      Self.leftWidth(
                        total: total,
                        fraction: (origin + event.translation.width) / max(total - 1, 1))
                      / max(total - 1, 1)
                  }.onEnded { _ in dragOrigin = nil }
              )
              .onTapGesture(count: 2) { fraction = 0.5 }
          }.zIndex(1)
        }
        if mode == .split || mode == .preview {
          Preview(text: $text, size: size, locked: locked)
            .frame(width: mode == .split ? max(0, total - left - 1) : total)
        }
      }.frame(height: geo.size.height)
    }.onChange(of: mode) { _, _ in
      fraction = 0.5
      dragOrigin = nil
    }
  }
}

private struct NoteLength: View {
  let source: String
  let saving: Bool
  @State private var count: Int?
  var body: some View {
    if source.utf8.count <= 1024 {
      Text(saving ? "저장 중…" : "\(source.count)자")
    } else {
      Text(saving ? "저장 중…" : count.map { "\($0)자" } ?? "…")
        .task(id: saving ? nil : DocumentVersion(source: source)) {
          guard !saving else { return }
          let snapshot = source
          if let value = await DocumentWork.run({ snapshot.count }), !Task.isCancelled {
            count = value
          }
        }
    }
  }
}
