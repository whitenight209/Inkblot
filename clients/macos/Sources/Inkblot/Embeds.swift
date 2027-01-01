import AVKit
import AppKit
import UniformTypeIdentifiers
import WebKit

enum InsertKind: String, CaseIterable, Codable {
  case grid = "복합 표"
  case link = "웹 링크"
  case youtube = "YouTube"
  case video = "동영상"
  case code = "코드 블록"
  case callout = "강조 상자"
  case toggle = "접기"
  case divider = "구분선"
  case image = "이미지"
  case file = "파일"
  case toc = "목차"
  case math = "수식"
  case diagram = "다이어그램"
  case date = "날짜"
  case status = "상태"
  case decision = "결정"
  case page = "페이지 링크"
  var symbol: String {
    switch self {
    case .code: "chevron.left.forwardslash.chevron.right"
    case .callout: "lightbulb"
    case .toggle: "chevron.right.circle"
    case .divider: "minus"
    case .image: "photo"
    case .file: "paperclip"
    case .toc: "list.bullet.indent"
    case .math: "function"
    case .diagram: "point.3.connected.trianglepath.dotted"
    case .date: "calendar"
    case .status: "circle.fill"
    case .decision: "checkmark.seal"
    case .page: "doc.text"
    case .grid: "rectangle.split.3x3"
    case .link: "link"
    case .youtube: "play.rectangle.fill"
    case .video: "film"
    }
  }
}

struct Embed: Equatable {
  var kind: InsertKind
  var title: String
  var address = ""
  var grid: ComplexGrid?
  var detail = ""
  var option = ""
  static let gridPrefix = ":::inkblot-grid "
  static func web(_ s: String) -> URL? {
    guard let u = URL(string: s), ["https", "http"].contains(u.scheme?.lowercased() ?? ""),
      u.host?.isEmpty == false, u.user == nil, u.password == nil
    else { return nil }
    return u
  }
  static func youtubeID(_ url: URL) -> String? {
    let host = url.host?.lowercased() ?? ""
    let parts = url.pathComponents.dropFirst()
    var code: String?
    if host == "youtu.be" || host == "www.youtu.be" {
      code = parts.first
    } else if [
      "www.youtube.com", "youtube.com", "m.youtube.com", "www.youtube-nocookie.com",
      "music.youtube.com", "youtube-nocookie.com",
    ].contains(host) {
      if ["shorts", "embed", "live"].contains(parts.first ?? "") {
        code = parts.dropFirst().first
      } else if parts.first == "watch" {
        code =
          URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first {
            $0.name == "v"
          }?.value
      }
    }
    guard let code, code.wholeMatch(of: /[a-zA-Z0-9_-]{11}/) != nil else { return nil }
    return code
  }
  static func parse(_ raw: String) -> Embed? {
    guard let first = raw.utf8.first, [33, 45, 58, 91, 96].contains(first) else { return nil }
    if let block = parseExtra(raw) { return block }
    if raw.hasPrefix(gridPrefix),
      let grid = try? JSONDecoder().decode(
        ComplexGrid.self, from: Data(raw.dropFirst(gridPrefix.count).utf8)), grid.valid
    {
      return Embed(kind: .grid, title: "복합 표", grid: grid)
    }
    guard let m = raw.wholeMatch(of: /(!?)\[([^\]\n]*)\]\(([^\s]+)\)/) else { return nil }
    let title = String(m.2)
    let address = String(m.3)
    if m.1 == "!" {
      guard
        ClipStore.localName(address) != nil
          || (web(address) != nil
            && ["mp4", "mov", "m4v", "m3u8"].contains(web(address)!.pathExtension.lowercased()))
      else { return nil }
      return Embed(kind: .video, title: title, address: address)
    }
    guard let url = web(address) else { return nil }
    return Embed(kind: youtubeID(url) == nil ? .link : .youtube, title: title, address: address)
  }
  var source: String {
    if kind.extra { return extraSource }
    if let grid {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
      guard let data = try? encoder.encode(grid) else { return "" }
      return Self.gridPrefix + String(decoding: data, as: UTF8.self)
    }
    let name = title.replacingOccurrences(of: "]", with: "］").replacingOccurrences(
      of: "\n", with: " ")
    return (kind == .video ? "!" : "") + "[" + name + "](" + address + ")"
  }
  func displayHeight(expanded: Bool) -> CGFloat { kind == .toggle && !expanded ? 52 : height }
  var height: CGFloat {
    switch kind {
    case .divider: 34
    case .date, .status, .page, .file: 62
    case .toggle, .callout, .decision: 122
    case .math: 154
    case .code, .toc, .diagram: 196
    case .link: 64
    case .grid: min(305, CGFloat(grid?.cells.count ?? 1) * 44 + 55)
    default: 286
    }
  }
  var playerRequest: URLRequest? {
    guard let url = Self.web(address), let id = Self.youtubeID(url),
      let target = URL(
        string: "https://www.youtube-nocookie.com/embed/" + id + "?autoplay=1&playsinline=1")
    else { return nil }
    var request = URLRequest(url: target)
    if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      let value = components.queryItems?.first(where: { ["t", "start"].contains($0.name) })?.value,
      let match = value.wholeMatch(of: /(?:(\d{1,4})h)?(?:(\d{1,6})m)?(?:(\d{1,8})s?)?/),
      !value.isEmpty {
      let hours = match.1.flatMap { Int($0) } ?? 0
      let minutes = match.2.flatMap { Int($0) } ?? 0
      let seconds = match.3.flatMap { Int($0) } ?? 0
      request.url = target.appending(queryItems: [.init(name: "start", value: String(hours * 3600 + minutes * 60 + seconds))])
    }
    let identifier = Bundle.main.bundleIdentifier ?? "local.inkblot.native"
    request.setValue("https://\(identifier)/", forHTTPHeaderField: "Referer")
    return request
  }
}

enum ClipStore {
  static var folder: URL {
    (Session.demo ?? URL.applicationSupportDirectory.appending(path: "InkblotNative")).appending(
      path: "Videos")
  }
  static func localName(_ address: String) -> String? {
    guard address.hasPrefix("inkblot-video:") else { return nil }
    let name = String(address.dropFirst("inkblot-video:".count))
    let parts = name.components(separatedBy: ".")
    guard parts.count == 2, UUID(uuidString: parts[0]) != nil,
      ["mp4", "mov", "m4v"].contains(parts[1])
    else { return nil }
    return name
  }
  static func resolve(_ address: String, in directory: URL) -> URL? {
    if let name = localName(address) {
      let url = directory.appending(path: name)
      guard FileManager.default.fileExists(atPath: url.path),
        url.resolvingSymlinksInPath().deletingLastPathComponent().path
          == directory.resolvingSymlinksInPath().path
      else { return nil }
      return url
    }
    return Embed.web(address)
  }
  static func store(_ input: URL, in directory: URL) async throws -> String {
    let ext = input.pathExtension.lowercased()
    guard input.isFileURL, ["mp4", "mov", "m4v"].contains(ext),
      try input.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
      !(try await AVURLAsset(url: input).loadTracks(withMediaType: .video)).isEmpty
    else { throw CocoaError(.fileReadUnsupportedScheme) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let dest = directory.appending(path: UUID().uuidString + "." + ext)
    try FileManager.default.copyItem(at: input.resolvingSymlinksInPath(), to: dest)
    return "inkblot-video:" + dest.lastPathComponent
  }
}

@MainActor struct TubePlayer {
  let request: URLRequest
  func makeView() -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.mediaTypesRequiringUserActionForPlayback = []
    let view = WKWebView(frame: .zero, configuration: config)
    view.load(request)
    return view
  }
  static func dismantleNSView(_ view: WKWebView, coordinator: ()) {
    view.stopLoading()
    view.pauseAllMediaPlayback()
  }
}

@MainActor struct InlinePlayer {
  let url: URL
  func makeView() -> AVPlayerView {
    let view = AVPlayerView()
    view.controlsStyle = .inline
    view.showsFullScreenToggleButton = true
    view.player = AVPlayer(url: url)
    view.player?.play()
    return view
  }
  static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
    view.player?.pause()
    view.player = nil
  }
}

struct EmbedRequest: Identifiable {
  var id = UUID()
  var item: Embed
  var existing: Bool
  var plan: PagePlan?
  var save: (Embed?) -> Void
}
final class EmbedPanel: FormPanel {
  let request: EmbedRequest
  var draft: Embed
  let pages: [Note]
  let createPage: (String) throws -> Void
  var picked: URL?
  let name = NSTextField()
  let address = NSTextField()
  let fileLabel = NSTextField(labelWithString: "")
  let pageName = NSTextField()
  let pagePicker = Choice([])
  let extra = NSView()
  var newPage = false
  var coordinator: BlockInput.Coordinator?
  var grid: GridCanvas?
  let cellInput = NSTextField()
  let across = Choice([]), down = Choice([]), columnWidth = Choice([])
  var r = 0, c = 0
  init(
    request: EmbedRequest, draft: Embed, pages: [Note],
    createPage: @escaping (String) throws -> Void
  ) {
    self.request = request
    self.draft = draft
    self.pages = pages
    self.createPage = createPage
    super.init(draft.kind.rawValue, draft.kind == .grid ? 670 : 475)
    let kind = draft.kind
    name.stringValue = draft.title
    name.placeholderString = kind == .status ? "추가 설명 (선택)" : "표시할 제목"
    address.stringValue = draft.address
    address.placeholderString = kind == .video ? "직접 재생 가능한 동영상 URL" : "https://"
    if ![.code, .divider, .toc, .page, .grid].contains(kind) {
      add(name)
      initialFirstResponder = name
    }
    func options(_ values: [String]) {
      let choice = Choice(values, values.firstIndex(of: draft.option) ?? 0)
      choice.change = { [weak self] i in
        self?.draft.option = values[i]
        if kind == .code {
          self?.coordinator?.language = values[i]
          self?.coordinator?.refresh()
        }
      }
      add(choice)
    }
    switch kind {
    case .grid: buildGrid()
    case .code: options(Embed.languages)
    case .callout: options(Embed.tones)
    case .status: options(Embed.stages)
    case .decision: options(["제안", "채택", "기각", "보류"])
    case .page:
      if !request.existing {
        let type = Choice(["기존 메모 연결", "새 메모 만들기"])
        type.change = { [weak self] i in self?.choosePage(i == 1) }
        add(type)
      }
      pagePicker.addItem(withTitle: "메모 선택")
      for note in pages {
        pagePicker.addItem(withTitle: note.title + " · " + note.id.uuidString.prefix(8))
      }
      pagePicker.selectItem(at: (pages.firstIndex { $0.id.uuidString == draft.address } ?? -1) + 1)
      pagePicker.change = { [weak self] i in
        self?.draft.address = i > 0 ? pages[i - 1].id.uuidString : ""
        self?.draft.title = i > 0 ? pages[i - 1].title : ""
      }
      add(pagePicker)
      pageName.placeholderString = "새 메모 제목"
      pageName.frame = pagePicker.frame
      pageName.isHidden = true
      canvas.addSubview(pageName)
      if !request.existing { hint("새 메모는 현재 폴더에 초안으로 만듭니다. 실행 취소는 링크만 제거합니다.") }
    case .date:
      let date = NSDatePicker()
      date.datePickerElements = .yearMonthDay
      date.dateValue = Embed.calendarDate(draft.option) ?? Date()
      date.target = self
      date.action = #selector(pickDate(_:))
      add(date)
    case .file, .image, .video:
      fileLabel.stringValue = kind == .video ? "MP4 · MOV · M4V" : draft.option
      fileLabel.lineBreakMode = .byTruncatingMiddle
      row([
        ClickButton("파일 선택…") { [weak self] in self?.pickFile() }, fileLabel,
        ClickButton("선택 해제") { [weak self] in self?.clearFile() },
      ])
      if kind == .video { add(address) }
    case .youtube, .link: add(address)
    case .diagram:
      hint(
        "한 줄에 A -> B -> C 또는 A → B. 첫 줄이 flowchart LR이면 A -->|예| B 도 지원합니다. 도형·스타일·다른 Mermaid 문법은 지원하지 않습니다."
      )
    case .math:
      hint(#"한 줄 수식 · 중첩 분수/근호, 첨자, 일부 기호. 예) \frac{a}{b} · \sqrt{x} · \pi. 미지원 수식은 원문으로 저장합니다."#)
    case .toc: hint("문서의 제목 1~6을 자동으로 모아 표시합니다.")
    case .divider: hint("가로 구분선")
    default: break
    }
    if [.code, .callout, .toggle, .decision, .math, .diagram].contains(kind) {
      let input = BlockInput(
        text: ValueLink(
          get: { [weak self] in self?.draft.detail ?? "" },
          set: { [weak self] value in
            self?.draft.detail = value
            self?.updateExample()
          }), language: kind == .code ? draft.option : "text")
      let delegate = input.makeCoordinator()
      coordinator = delegate
      let editor = input.makeView(delegate)
      editor.borderType = .bezelBorder
      add(editor, 190)
      initialFirstResponder = editor.documentView
      if [.diagram, .math].contains(kind) {
        add(extra, 115)
        updateExample()
      }
    }
    accept.title = request.existing ? "적용" : "삽입"
    accept.handler = { [weak self] in self?.submit() }
    finish(
      request.existing
        ? [
          ClickButton("본문에서 제거") { [weak self] in
            request.save(nil)
            self?.dismiss()
          }
        ] : [])
    #if DEBUG
      NotificationCenter.default.addObserver(
        self, selector: #selector(applyFixture), name: Notification.Name("RegressionApply"),
        object: nil)
      Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(340))
        guard let self, sheetParent != nil else { return }
        if kind == .page, let name = PageFixture.input {
          PageFixture.input = nil
          choosePage(true)
          pageName.stringValue = name
          if PageFixture.cancel { dismiss() } else { submit() }
        } else if let fixture = SlashFixture.next, fixture.0.kind == kind {
          SlashFixture.next = nil
          self.draft = fixture.0
          picked = fixture.1
          submit(readFields: false)
        }
      }
    #endif
  }
  #if DEBUG
    @objc func applyFixture() {
      if sheetParent != nil && Session.demo != nil && CommandLine.arguments.contains("--regression")
      {
        submit()
      }
    }
  #endif
  @objc func pickDate(_ sender: NSDatePicker) { draft.option = Embed.dateString(sender.dateValue) }
  func choosePage(_ value: Bool) {
    newPage = value
    pagePicker.isHidden = value
    pageName.isHidden = !value
    accept.title = value ? "만들고 연결" : "삽입"
    makeFirstResponder(value ? pageName : pagePicker)
  }
  func pickFile() {
    let p = NSOpenPanel()
    if draft.kind == .image { p.allowedContentTypes = [.image] }
    if draft.kind == .video {
      p.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .init(filenameExtension: "m4v")!]
    }
    guard p.runModal() == .OK, let url = p.url else { return }
    picked = url
    fileLabel.stringValue = url.lastPathComponent
    address.isEnabled = false
    if draft.kind != .video { draft.option = url.lastPathComponent }
    if draft.kind != .video || name.stringValue.isEmpty { name.stringValue = url.lastPathComponent }
  }
  func clearFile() {
    picked = nil
    fileLabel.stringValue = request.item.option
    draft.option = request.item.option
    address.isEnabled = true
    name.stringValue = request.item.title
  }
  func updateExample() {
    extra.subviews.forEach { $0.removeFromSuperview() }
    if draft.kind == .math { extra.fill(Formula.view(draft.detail).scroller()) }
    if draft.kind == .diagram {
      if let edges = FlowEdge.parse(draft.detail), edges.count <= 100 {
        extra.fill(FlowDiagram(graph: FlowLayout(edges)).scroller())
      } else {
        extra.fill(NSTextField(wrappingLabelWithString: "지원하지 않는 경로입니다. 미리보기는 최대 100개 연결입니다."))
      }
    }
  }
  func buildGrid() {
    let grid = GridCanvas(draft.grid ?? ComplexGrid())
    self.grid = grid
    let header = ClickButton("제목 행") {}
    header.setButtonType(.switch)
    header.state = grid.grid.header ? .on : .off
    header.handler = { [weak header] in grid.grid.header = header?.state == .on }
    var tools = [NSView]()
    for (name, row, add) in [
      ("행 추가", true, true), ("열 추가", false, true), ("행 삭제", true, false), ("열 삭제", false, false),
    ] {
      tools.append(
        ClickButton(name) { [weak self] in
          guard let self else { return }
          syncCell()
          let i = row ? r : c
          if add {
            guard row ? grid.grid.cells.count < 100 : grid.grid.widths.count < 24 else { return }
            grid.grid.add(row: row, at: i + 1)
          } else {
            grid.grid.remove(row: row, at: i)
          }
          choose(add ? r : 0, add ? c : 0)
        })
    }
    row(tools + [header])
    add(grid.scroller(), 208)
    grid.select = { [weak self] r, c in
      self?.syncCell()
      self?.choose(r, c)
    }
    cellInput.placeholderString = "선택한 셀의 내용"
    add(cellInput, 48)
    cellInput.cell?.wraps = true
    cellInput.cell?.isScrollable = false
    columnWidth.change = { [weak self] i in if let self { grid.grid.widths[c] = 80 + 10 * i } }
    row([
      columnWidth, across, down, ClickButton("병합") { [weak self] in self?.merge(false) },
      ClickButton("분할") { [weak self] in self?.merge(true) },
    ])
    choose(0, 0)
    hint("셀 선택 후 내용을 편집하세요. 병합으로 가린 셀은 분할하면 다시 나타납니다.")
  }
  func syncCell() { grid?.grid.cells[r][c] = cellInput.stringValue }
  func choose(_ row: Int, _ col: Int) {
    guard let grid else { return }
    let span = grid.grid.span(row, col)
    grid.selected = span
    r = span.row
    c = span.col
    cellInput.stringValue = grid.grid.cells[r][c]
    columnWidth.removeAllItems()
    columnWidth.addItems(
      withTitles: stride(from: 80, through: 400, by: 10).map { "열 너비 " + String($0) })
    columnWidth.selectItem(at: (grid.grid.widths[c] - 80) / 10)
    across.removeAllItems()
    across.addItems(withTitles: (1...(grid.grid.widths.count - c)).map { "가로 " + String($0) })
    across.selectItem(at: span.across - 1)
    down.removeAllItems()
    down.addItems(withTitles: (1...(grid.grid.cells.count - r)).map { "세로 " + String($0) })
    down.selectItem(at: span.down - 1)
    problem = ""
  }
  func merge(_ split: Bool) {
    syncCell()
    if grid?.grid.merge(
      .init(
        row: r, col: c, down: split ? 1 : down.indexOfSelectedItem + 1,
        across: split ? 1 : across.indexOfSelectedItem + 1)) == true
    {
      choose(r, c)
    } else {
      problem = "다른 병합 셀과 겹칩니다. 먼저 분할하세요."
    }
  }
  func submit(readFields: Bool = true) {
    guard !busy else { return }
    makeFirstResponder(nil)
    if readFields {
      if name.superview != nil { draft.title = name.stringValue }
      if address.superview != nil { draft.address = address.stringValue }
      if let grid {
        syncCell()
        draft.grid = grid.grid
      }
    }
    busy = true
    Task { [self] in
      defer { busy = false }
      do {
        if newPage {
          try createPage(pageName.stringValue)
          dismiss()
          return
        }
        if draft.kind.extra {
          if let picked {
            draft.address = try AssetLibrary.add(picked, image: draft.kind == .image)
          }
          if draft.kind == .diagram && !draft.validExtra {
            problem = "다이어그램 화살표나 라벨을 확인하세요."
            return
          }
          guard draft.validExtra, Embed.parse(draft.source) == draft else {
            problem = "입력 내용을 확인하세요. 파일이나 연결할 페이지가 필요한 경우 먼저 선택하세요."
            return
          }
          request.save(draft)
          dismiss()
          return
        }
        if let picked { draft.address = try await ClipStore.store(picked, in: ClipStore.folder) }
        draft.address = draft.address.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.title.isEmpty { draft.title = draft.kind.rawValue }
        guard let result = Embed.parse(draft.source),
          result.kind == draft.kind || (draft.kind == .link && result.kind == .youtube)
        else {
          problem = "주소와 형식을 확인하세요. YouTube는 동영상 주소를 입력하세요."
          return
        }
        request.save(result)
        dismiss()
      } catch { problem = error.localizedDescription }
    }
  }
}
