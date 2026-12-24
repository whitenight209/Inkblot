import AppKit

@MainActor final class NoteDetail: NSView, NSSplitViewDelegate {
  weak var w: Workspace?
  let bodyPane = NSView()
  let date = NSTextField(labelWithString: "")
  let status = NSTextField(labelWithString: "")
  let length = NSTextField(labelWithString: "")
  let transition = ClickButton("") {}
  let create = ClickButton("새로운 메모") {}
  let attachments = NSStackView()
  let modes = NSSegmentedControl(
    labels: Mode.allCases.map { $0.rawValue }, trackingMode: .selectOne, target: nil, action: nil)
  let head = NSStackView(), foot = NSStackView()
  var noteID: UUID?
  var mode: Mode?
  var locked = false
  var editor: NSScrollView?
  var source: Editor.Coordinator?
  var preview: Preview?
  var split: NSSplitView?
  var fraction: CGFloat = 0.5
  var previous: String?
  var previousSize: Double?
  var countTask: Task<Void, Never>?
  var count: Int?
  var files: [UUID] = []
  var panel: NSWindow?
  var panelID: UUID?
  var table: Block? { didSet { w?.invalidate() } }
  let tableID = UUID()
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true

    for label in [date, status, length] {
      label.font = .systemFont(ofSize: 11)
      label.textColor = .secondaryLabelColor
      label.lineBreakMode = .byTruncatingTail
      label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    modes.target = self
    modes.action = #selector(pickPaneMode)
    modes.controlSize = .small
    transition.handler = { [weak self] in
      guard let w = self?.w, let n = w.current else { return }
      if n.deleted != nil { w.restore(n) } else { w.requestTransition(n) }
    }
    create.handler = { [weak self] in self?.w?.create() }
    date.alignment = .center
    head.setViews([status], in: .leading)
    head.setViews([date], in: .center)
    head.setViews([transition], in: .trailing)
    foot.setViews([length], in: .leading)
    foot.setViews([modes], in: .trailing)
    for v in [bodyPane, head, foot, attachments, create] {
      addSubview(v)
      v.translatesAutoresizingMaskIntoConstraints = false
    }
    NSLayoutConstraint.activate([
      head.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 5),
      head.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      head.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      attachments.leadingAnchor.constraint(equalTo: head.leadingAnchor),
      attachments.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 4),
      attachments.trailingAnchor.constraint(lessThanOrEqualTo: head.trailingAnchor),
      bodyPane.leadingAnchor.constraint(equalTo: leadingAnchor),
      bodyPane.trailingAnchor.constraint(equalTo: trailingAnchor),
      bodyPane.topAnchor.constraint(equalTo: attachments.bottomAnchor, constant: 4),
      bodyPane.bottomAnchor.constraint(equalTo: foot.topAnchor, constant: -6),
      foot.leadingAnchor.constraint(equalTo: head.leadingAnchor),
      foot.trailingAnchor.constraint(equalTo: head.trailingAnchor),
      foot.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
      foot.heightAnchor.constraint(equalToConstant: 24),
      create.centerXAnchor.constraint(equalTo: centerXAnchor),
      create.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }
  required init?(coder: NSCoder) { nil }
  override func draw(_ rect: NSRect) {
    NSColor.textBackgroundColor.setFill()
    rect.fill()
  }
  @objc func pickPaneMode() { w?.mode = Mode.allCases[modes.selectedSegment] }
  func splitView(_ v: NSSplitView, constrainSplitPosition p: CGFloat, ofSubviewAt i: Int) -> CGFloat
  {
    fraction =
      NotePanes.leftWidth(total: v.bounds.width, fraction: p / max(1, v.bounds.width - 1))
      / max(1, v.bounds.width - 1)
    return fraction * (v.bounds.width - 1)
  }
  func splitView(_ v: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
    guard v.subviews.count == 2 else { return }
    let x = NotePanes.leftWidth(total: v.bounds.width, fraction: fraction)
    v.subviews[0].frame = NSRect(x: 0, y: 0, width: x, height: v.bounds.height)
    v.subviews[1].frame = NSRect(
      x: x + 1, y: 0, width: max(0, v.bounds.width - x - 1), height: v.bounds.height)
  }
  func update(_ w: Workspace) {
    self.w = w
    let note = w.current
    let rebuild = noteID != note?.id || mode != w.mode || locked != !w.editable
    if rebuild {
      if let editor { RichEditor.dismantleNSView(editor, coordinator: ()) }
      w.controller.view = nil
      bodyPane.subviews.forEach { $0.removeFromSuperview() }
      editor = nil
      source = nil
      preview = nil
      split = nil
      previous = nil
      mode = w.mode
      noteID = note?.id
      locked = !w.editable
      countTask?.cancel()
      for v in [head, foot, bodyPane, attachments] { v.isHidden = note == nil }
      create.isHidden = note != nil
    }
    defer { sheets(w) }
    guard let n = note else { return }
    date.stringValue = n.updated.formatted(date: .abbreviated, time: .shortened)
    status.stringValue = n.deleted == nil ? n.status.title : "최근 삭제된 항목"
    status.textColor = n.status == .published ? .systemGreen : .secondaryLabelColor
    transition.title = n.deleted != nil ? "복구" : locked ? "편집으로 전환" : "게시"
    transition.toolTip = "앱에서 읽기 전용으로 표시 · 웹 공개 없음"
    modes.isHidden = locked
    modes.selectedSegment = Mode.allCases.firstIndex(of: w.mode)!
    if rebuild || files != n.attachments.map({ $0.id }) {
      files = n.attachments.map { $0.id }
      attachments.views.forEach { attachments.removeView($0) }
      if !files.isEmpty {
        let button = ClickButton("첨부 파일 " + String(files.count) + "개") {}
        button.handler = { [weak self, weak button] in
          guard let w = self?.w, let n = w.current, let button else { return }
          let menu = NSMenu()
          for file in n.attachments {
            let list = menu.branch(file.name)
            if NSImage(data: file.data) != nil {
              list.command("보기") { w.media = MediaTarget(note: n.id, file: file) }
            }
            list.command("다른 이름으로 저장…") { w.saveAttachment(file) }
            if n.canEdit {
              list.command("첨부 파일 삭제…") {
                if w.confirm("첨부 파일을 삭제하겠습니까?", file.name) {
                  w.store.editContent(n.id) { $0.attachments.removeAll { $0.id == file.id } }
                }
              }
            }
          }
          menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
        }
        attachments.addArrangedSubview(button)
      }
    }
    let changed = previous?.utf8.elementsEqual(n.body.utf8) != true
    if changed {
      countTask?.cancel()
      count = nil
      countTask = Task { [weak self] in
        let total = await DocumentWork.run { n.body.count }
        guard !Task.isCancelled else { return }
        self?.count = total
        self?.updateLength()
      }
    }
    updateLength()
    if !changed && previousSize == w.size { return }
    previous = n.body
    previousSize = w.size
    let text = w.bodyBinding(n)
    if !locked && w.mode == .rich {
      let rich = RichEditor(
        text: text, controller: w.controller, size: w.size,
        table: { [weak self] in self?.table = $0 },
        unsupported: { [weak w] in w?.message = "복잡한 선택 영역은 원문에서 편집해 주세요. 표는 클릭해서 편집할 수 있습니다." })
      if editor == nil {
        editor = rich.makeScroll()
        bodyPane.fill(editor!)
        bodyPane.layoutSubtreeIfNeeded()
      }
      rich.updateNSView(editor!)
      return
    }
    if !locked && w.mode != .preview {
      let raw = Editor(text: text, controller: w.controller, size: w.size)
      if editor == nil {
        let coordinator = raw.makeCoordinator()
        source = coordinator
        editor = raw.makeScroll(coordinator: coordinator)
        if w.mode == .source {
          bodyPane.fill(editor!)
          return
        }
      }
      raw.updateNSView(editor!, coordinator: source!)
      if w.mode == .source { return }
    }
    if let preview {
      preview.open(text, size: w.size, locked: locked)
      return
    }
    let host = Preview(frame: bodyPane.bounds)
    preview = host
    host.editTable = { [weak self] block in self?.table = block }
    host.open(text, size: w.size, locked: locked)
    if let editor {
      let panes = PaneSplit(frame: bodyPane.bounds)
      panes.isVertical = true
      panes.dividerStyle = .thin
      panes.addArrangedSubview(editor)
      panes.addArrangedSubview(host)
      panes.reset = { [weak self, weak panes] in
        self?.fraction = 0.5
        panes?.adjustSubviews()
      }
      panes.delegate = self
      split = panes
      bodyPane.fill(panes)
      splitView(panes, resizeSubviewsWithOldSize: .zero)
    } else {
      bodyPane.fill(host)
    }
  }
  func updateLength() {
    length.stringValue =
      (count.map { String($0) + "자" } ?? "…")
      + (locked
        ? " · 읽기 전용" : w?.store.dirty == true ? " · 저장 중…" : mode == .rich ? " · 빈 줄에서 / 입력" : "")
  }
  func sheets(_ w: Workspace) {
    let request = w.controller.embedRequest
    let key = request?.id ?? w.media?.id ?? w.exporting?.id ?? (table == nil ? nil : tableID)
    if let panel {
      if key != panelID { w.window.endSheet(panel) }
      return
    }
    guard let key, w.window.attachedSheet == nil else { return }
    func present(_ sheet: FormPanel, _ end: @escaping () -> Void) {
      panel = sheet
      panelID = key
      w.window.beginSheet(sheet) { [weak self] _ in
        self?.panel = nil
        self?.panelID = nil
        end()
        w.invalidate()
      }
    }
    if let request {
      present(
        EmbedPanel(
          request: request, draft: request.item,
          pages: w.db.notes.filter { $0.deleted == nil && $0.id != w.selection },
          createPage: { try w.insertPage($0, request: request) })
      ) {
        if w.controller.embedRequest?.id == key { w.controller.embedRequest = nil }
      }
    } else if let target = w.media {
      present(w.mediaPanel(target)) { if w.media?.id == key { w.media = nil } }
    } else if let note = w.exporting {
      present(ExportSheet(note: note)) { w.exporting = nil }
    } else if let table, let n = w.current, n.canEdit {
      let lines = n.body.components(separatedBy: "\n")
      let separator = lines.indices.contains(table.id + 1) ? lines[table.id + 1] : ""
      let binding = ValueLink<String>(
        get: { w.bodyBinding(n).wrappedValue },
        set: { value in
          if let v = w.controller.view as? RichView, w.selection == n.id, w.editable {
            v.commit(value, v.selectedRange())
          } else if w.selection == n.id, w.editable {
            w.bodyBinding(n).wrappedValue = value
          }
        })
      present(
        TableEditor(text: binding, block: table, table: MarkdownTable(table, separator: separator))
      ) { [weak self] in self?.table = nil }
    }
  }
}

private final class PaneSplit: NSSplitView {
  var reset: (() -> Void)?
  override func mouseDown(with event: NSEvent) {
    if event.clickCount == 2 { reset?() } else { super.mouseDown(with: event) }
  }
}
