import AppKit

@MainActor final class NoteDetail: NSView {
  weak var w: Workspace?
  let bodyPane = NSView()
  let date = NSTextField(labelWithString: "")
  let status = NSTextField(labelWithString: "")
  let length = NSTextField(labelWithString: "")
  let transition = ClickButton("") {}
  let create = ClickButton("새로운 메모") {}
  private let emptyState = NSStackView()
  private let emptyTitle = NSTextField(labelWithString: "")
  private let emptyIcon = NSImageView()
  let attachments = NSStackView()
  let tagStrip = TagStrip()
  private lazy var stripHeight = tagStrip.heightAnchor.constraint(equalToConstant: 0)
  let addTags = ClickButton("태그 추가", icon: "tag") {}
  let head = NSStackView(), foot = NSStackView()
  var noteID: UUID?
  var mode: Mode?
  var locked = false
  var editor: NSScrollView?
  var previous: DocumentNode?
  var previousSize: Double?
  var countTask: Task<Void, Never>?
  var count: Int?
  var files: [UUID] = []
  var panel: NSWindow?
  var panelID: UUID?
  var relockAfterPanel = false
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true

    for label in [date, status, length] {
      label.font = .systemFont(ofSize: 11)
      label.textColor = .secondaryLabelColor
      label.lineBreakMode = .byTruncatingTail
      label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }
    transition.handler = { [weak self] in
      guard let w = self?.w, let n = w.current else { return }
      if n.deleted != nil { w.restore(n) } else { w.requestTransition(n) }
    }
    create.handler = { [weak self] in
      guard let w = self?.w else { return }
      if w.searchRequest != nil { w.query = ""; w.selectFirst() } else { w.create() }
    }
    emptyTitle.font = .systemFont(ofSize: 17, weight: .semibold)
    emptyTitle.textColor = .secondaryLabelColor
    emptyIcon.symbolConfiguration = .init(pointSize: 32, weight: .regular)
    emptyIcon.contentTintColor = .tertiaryLabelColor
    emptyState.orientation = .vertical
    emptyState.alignment = .centerX
    emptyState.spacing = 12
    for child in [emptyIcon, emptyTitle, create] { emptyState.addArrangedSubview(child) }
    date.alignment = .center
    transition.controlSize = .small
    addTags.isBordered = false
    addTags.contentTintColor = .secondaryLabelColor
    addTags.controlSize = .small
    addTags.handler = { [weak self] in
      guard let w = self?.w, let id = w.current?.id else { return }
      w.editTags(.note(id))
    }
    head.setViews([status, addTags], in: .leading)
    head.setViews([date], in: .center)
    head.setViews([transition], in: .trailing)
    foot.setViews([length], in: .leading)
    for v in [bodyPane, head, foot, tagStrip, attachments, emptyState] {
      addSubview(v)
      v.translatesAutoresizingMaskIntoConstraints = false
    }
    NSLayoutConstraint.activate([
      head.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 5),
      head.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      head.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      attachments.leadingAnchor.constraint(equalTo: head.leadingAnchor),
      tagStrip.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 4),
      tagStrip.leadingAnchor.constraint(equalTo: head.leadingAnchor),
      tagStrip.trailingAnchor.constraint(equalTo: head.trailingAnchor),
      stripHeight,
      attachments.topAnchor.constraint(equalTo: tagStrip.bottomAnchor),
      attachments.trailingAnchor.constraint(lessThanOrEqualTo: head.trailingAnchor),
      bodyPane.leadingAnchor.constraint(equalTo: leadingAnchor),
      bodyPane.trailingAnchor.constraint(equalTo: trailingAnchor),
      bodyPane.topAnchor.constraint(equalTo: attachments.bottomAnchor, constant: 4),
      bodyPane.bottomAnchor.constraint(equalTo: foot.topAnchor, constant: -6),
      foot.leadingAnchor.constraint(equalTo: head.leadingAnchor),
      foot.trailingAnchor.constraint(equalTo: head.trailingAnchor),
      foot.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
      foot.heightAnchor.constraint(equalToConstant: 24),
      emptyState.centerXAnchor.constraint(equalTo: centerXAnchor),
      emptyState.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }
  required init?(coder: NSCoder) { nil }
  override func draw(_ rect: NSRect) {
    NSColor.textBackgroundColor.setFill()
    rect.fill()
  }
  func update(_ w: Workspace) {
    self.w = w
    let note = w.current
    let hasTags = note?.assignedTags?.isEmpty == false
    addTags.isHidden = hasTags || note?.deleted != nil
    tagStrip.isHidden = !hasTags
    stripHeight.constant = hasTags ? 24 : 0
    tagStrip.update(note, in: w)
    let rebuild = noteID != note?.id || mode != w.mode || locked != !w.editable
    if rebuild {
      w.controller.view = nil
      bodyPane.subviews.forEach { $0.removeFromSuperview() }
      editor = nil
      previous = nil
      mode = w.mode
      noteID = note?.id
      locked = !w.editable
      countTask?.cancel()
      for v in [head, foot, bodyPane, attachments] { v.isHidden = note == nil }
      emptyState.isHidden = note != nil
    }
    defer { sheets(w) }
    guard let n = note else {
      let search = w.searchRequest != nil
      let trash = w.scope == .trash
      emptyIcon.image = NSImage(systemSymbolName: search ? "magnifyingglass" : trash ? "trash" : "note.text", accessibilityDescription: nil)
      emptyTitle.stringValue = search ? "검색 결과 없음" : trash ? "최근 삭제된 메모 없음" : "메모 없음"
      create.title = search ? "검색 지우기" : "새로운 메모"
      create.isHidden = trash && !search
      return
    }
    date.stringValue = n.updated.formatted(date: .abbreviated, time: .shortened)
    status.stringValue = n.deleted == nil ? n.status.title : "최근 삭제된 항목"
    status.textColor = .secondaryLabelColor
    transition.title = n.deleted != nil ? "복구" : locked ? "편집으로 전환" : "게시"
    transition.toolTip = "앱에서 읽기 전용으로 표시 · 웹 공개 없음"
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
    if previous != n.document || previousSize != w.size {
      let tree: TreeTextView
      if let existing = editor?.documentView as? TreeTextView {
        tree = existing
      } else {
        let scroll = TreeTextView.scrollableTextView()
        scroll.useSmallScrollers()
        guard let view = scroll.documentView as? TreeTextView else { return }
        tree = view
        tree.configure(w, note: n)
        editor = scroll
        bodyPane.fill(scroll)
        bodyPane.layoutSubtreeIfNeeded()
        w.controller.view = tree
      }
      tree.load(n.document, size: w.size)
      previous = n.document
      previousSize = w.size
      count = n.document.plain.count
    }
    updateLength()
  }
  func updateLength() {
    length.stringValue =
      (count.map { String($0) + "자" } ?? "…")
      + (locked ? " · 읽기 전용" : w?.store.dirty == true ? " · 저장 중…" : "")
  }
  func sheets(_ w: Workspace) {
    let request = w.controller.embedRequest
    let key = request?.id ?? w.media?.id ?? w.exporting?.id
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
        if self?.relockAfterPanel == true {
          self?.relockAfterPanel = false
          w.closeFolders()
        }
        w.invalidate()
      }
    }
    if let request {
      present(
        EmbedPanel(
          request: request, draft: request.item,
          pages: w.visibleLibrary.notes.filter { $0.deleted == nil && $0.id != w.selection },
          createPage: { try w.insertPage($0, request: request) })
      ) {
        if w.controller.embedRequest?.id == key { w.controller.embedRequest = nil }
      }
    } else if let target = w.media {
      present(w.mediaPanel(target)) { if w.media?.id == key { w.media = nil } }
    } else if let note = w.exporting {
      present(ExportSheet(note: note)) { w.exporting = nil }
    }
  }
}
