import AppKit

struct PortableMarkdown {
  enum Flavor: String, CaseIterable {
    case common = "CommonMark"
    case gfm = "GFM"
  }
  enum Payload {
    case bytes(Data)
    case file(URL)
  }
  struct Resource {
    let path: String
    let source: Payload
    let label: String
  }
  let flavor: Flavor
  var output = ""
  var losses = [String]()
  var resources = [Resource]()
  private var include: Bool

  init(
    note: Note, flavor: Flavor, include: Bool, assets: URL = AssetLibrary.folder,
    videos: URL = ClipStore.folder
  ) {
    self.flavor = flavor
    self.include = include
    let lines = note.body.components(separatedBy: "\n")
    let blocks = Block.parse(note.body)
    var result = [String]()
    let outline = OutlineEntry.entries(note.body)
    for (i, b) in blocks.enumerated() {
      let end = i + 1 < blocks.count ? blocks[i + 1].id : lines.count
      let original = lines[b.id..<end].joined(separator: "\n")
      switch b.kind {
      case .code: result.append(original)
      case .table:
        result.append(
          flavor == .gfm ? "\n" + original + "\n" : table(MarkdownTable(b).cells, header: true))
      case .embed:
        if let item = Embed.parse(b.source) {
          result.append(
            "\n" + convert(item, outline: outline, assets: assets, videos: videos) + "\n")
        } else {
          result.append(original)
        }
      case .text:
        if original.hasPrefix(":::inkblot-") { warn("인식하지 못한 전용 블록은 원문 그대로 유지합니다.") }
        if original.contains("==") || original.contains("<u>") {
          warn("강조 표시와 밑줄은 원문을 유지하며 다른 앱에서 서식이 다를 수 있습니다.")
        }
        if flavor == .common, let match = original.firstMatch(of: /^(\s*[-*+] )\[([ xX])\] (.*)$/) {
          warn("체크리스트 → 일반 목록과 체크 기호")
          result.append(String(match.1) + (match.2 == " " ? "☐ " : "☑ ") + match.3)
        } else {
          if flavor == .common && original.contains("~~") { warn("취소선 표시는 원문 기호로 남습니다.") }
          result.append(original)
        }
      }
    }
    if !note.attachments.isEmpty {
      warn("상단 첨부 → 문서 끝의 파일 링크 또는 이름. 스케치 획과 OCR 메타데이터는 제외합니다.")
      for file in note.attachments {
        result.append(
          "\n" + resource(file.name, name: file.name, payload: .bytes(file.data), image: false))
      }
    }
    output = result.joined(separator: "\n")
  }
  mutating func warn(_ s: String) { if !losses.contains(s) { losses.append(s) } }
  static func escape(_ s: String) -> String {
    s.map { c in
      c.isNewline ? " " : ("\\`*_{}[]()<>!#|~".contains(c) ? "\\" + String(c) : String(c))
    }.joined()
  }
  static func fenced(_ value: String, _ lang: String) -> String {
    let fence = String(
      repeating: "`",
      count: max(
        3,
        (value.components(separatedBy: "\n").map {
          $0.drop(while: { $0 == " " }).prefix(while: { $0 == "`" }).count
        }.max() ?? 0) + 1))
    return fence + lang + "\n" + value + "\n" + fence
  }
  mutating func table(_ cells: [[String]], header: Bool) -> String {
    if flavor == .common {
      warn("표 → 탭으로 구분한 코드 블록. 열 정렬과 표 서식은 제외합니다.")
      return "\n"
        + Self.fenced(cells.map { $0.joined(separator: "\t") }.joined(separator: "\n"), "text")
        + "\n"
    }
    var rows = cells.map { $0.map(Self.escape) }
    if !header { rows.insert(Array(repeating: "", count: cells.first?.count ?? 0), at: 0) }
    rows.insert(Array(repeating: "---", count: rows.first?.count ?? 0), at: 1)
    return rows.map { "| " + $0.joined(separator: " | ") + " |" }.joined(separator: "\n")
  }
  mutating func resource(_ title: String, name: String, payload: Payload?, image: Bool) -> String {
    let label = Self.escape(title)
    guard include else {
      warn("이미지·파일·로컬 동영상 → 이름만 표시합니다. 파일 포함을 선택하면 복사됩니다.")
      return "📎 " + label
    }
    guard let payload else {
      warn("파일 없음 · " + title)
      return "📎 " + label + " (파일 없음)"
    }
    let ext = (name as NSString).pathExtension.lowercased()
    let suffix = ext.wholeMatch(of: /[a-z0-9]{1,12}/) == nil ? ".bin" : "." + ext
    let path = "assets/item-\(resources.count+1)" + suffix
    resources.append(Resource(path: path, source: payload, label: title))
    return (image ? "!" : "") + "[" + label + "](" + path + ")"
  }
  mutating func convert(_ b: Embed, outline: [OutlineEntry], assets: URL, videos: URL) -> String {
    let title = Self.escape(b.title)
    switch b.kind {
    case .code: return Self.fenced(b.detail, b.option)
    case .divider: return "---"
    case .grid:
      warn("복합 표 → 모든 셀을 펼칩니다. 병합·너비·셀 서식이 사라지고 가려진 값도 포함됩니다.")
      return table(b.grid?.cells ?? [], header: b.grid?.header ?? true)
    case .link, .youtube, .video:
      if let local = ClipStore.localName(b.address) {
        warn("로컬 동영상 → 재생기 대신 파일 링크 또는 제목")
        return resource(
          b.title, name: local, payload: ClipStore.resolve(b.address, in: videos).map(Payload.file),
          image: false)
      }
      if b.kind != .link { warn("YouTube·원격 동영상 → 웹 링크. 파일 다운로드는 없습니다.") }
      return "[" + title + "]("
        + b.address.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(
          of: ")", with: "%29"
        ).replacingOccurrences(of: "<", with: "%3C").replacingOccurrences(of: ">", with: "%3E")
        + ")"
    case .image, .file:
      return resource(
        b.title, name: b.option,
        payload: AssetLibrary.resolve(b.address, in: assets).map(Payload.file),
        image: b.kind == .image)
    case .page:
      warn("내부 페이지 → 제목만 표시합니다. 연결된 문서와 UUID는 내보내지 않습니다.")
      return "📄 " + title
    case .date, .status:
      warn("날짜·상태 → 정적 텍스트. 색과 선택 기능이 사라집니다.")
      return "**" + Self.escape(b.option) + "** " + title
    case .toc:
      warn("목차 → 정적 제목 목록. 자동 갱신과 이동 기능이 사라집니다.")
      return outline.map {
        String(repeating: "  ", count: max(0, $0.level - 1)) + "- " + Self.escape($0.title)
      }.joined(separator: "\n")
    case .callout, .decision, .toggle:
      warn("안내·결정·접기 → 인용문. 접힌 본문도 펼쳐서 내보냅니다.")
      return
        (["**" + title + "** " + Self.escape(b.option)] + b.detail.components(separatedBy: "\n"))
        .map { "> " + $0 }.joined(separator: "\n")
    case .math, .diagram:
      warn("수식·다이어그램 → 원문 코드 블록. 렌더링 결과는 제외합니다.")
      return title + "\n\n" + Self.fenced(b.detail, b.kind == .math ? "latex" : "text")
    }
  }
  func write(in parent: URL) throws -> URL {
    let fm = FileManager.default
    let id = UUID().uuidString
    let temp = parent.appending(path: ".inkblot-" + id)
    let dest = parent.appending(path: "Inkblot-" + flavor.rawValue + "-" + id.prefix(8))
    try fm.createDirectory(at: temp, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: temp) }
    try Data(output.utf8).write(to: temp.appending(path: "note.md"))
    if !resources.isEmpty {
      try fm.createDirectory(at: temp.appending(path: "assets"), withIntermediateDirectories: false)
    }
    for file in resources {
      let target = temp.appending(path: file.path)
      switch file.source {
      case .bytes(let data): try data.write(to: target)
      case .file(let url): try fm.copyItem(at: url, to: target)
      }
    }
    try fm.moveItem(at: temp, to: dest)
    return dest
  }
}

final class ExportSheet: FormPanel {
  let note: Note
  let flavor = Choice(PortableMarkdown.Flavor.allCases.map { $0.rawValue }, 1)
  let include = ClickButton("첨부와 본문 파일을 assets 폴더에 복사") {}
  let preview = NSTextView.scrollableTextView()
  var plan: PortableMarkdown?
  init(note: Note) {
    self.note = note
    super.init("호환 Markdown 내보내기", 510)
    let name = NSTextField(labelWithString: note.title)
    name.lineBreakMode = .byTruncatingTail
    name.toolTip = note.title
    add(name)
    flavor.setAccessibilityLabel("Markdown 형식")
    preview.borderType = .bezelBorder
    preview.autohidesScrollers = true
    preview.useSmallScrollers()
    include.setButtonType(.switch)
    flavor.change = { [weak self] _ in self?.refresh() }
    include.handler = { [weak self] in self?.refresh() }
    add(flavor)
    add(include)
    hint("새 폴더에 note.md를 만듭니다. 원본은 유지하며 게시 상태·폴더·고정 정보는 제외합니다.")
    add(preview, 270)
    accept.title = "저장할 폴더 선택…"
    accept.handler = { [weak self] in self?.savePlan() }
    finish()
    refresh()
  }
  func refresh() {
    let plan = PortableMarkdown(
      note: note, flavor: PortableMarkdown.Flavor.allCases[flavor.indexOfSelectedItem],
      include: include.state == .on)
    self.plan = plan
    let v = preview.documentView as! NSTextView
    v.isEditable = false
    v.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
    v.setAccessibilityLabel("내보내기 미리보기")
    v.textContainerInset = NSSize(width: 6, height: 8)
    let info = (plan.losses.map { "• " + $0 } + plan.resources.map { $0.label + " → " + $0.path })
    v.string = info.isEmpty ? plan.output : info.joined(separator: "\n") + "\n\n" + plan.output
    v.scrollToBeginningOfDocument(nil)
  }
  func savePlan() {
    let p = NSOpenPanel()
    p.canChooseFiles = false
    p.canChooseDirectories = true
    p.canCreateDirectories = true
    guard let plan, p.runModal() == .OK, let url = p.url else { return }
    do {
      let dest = try plan.write(in: url)
      dismiss()
      NSWorkspace.shared.activateFileViewerSelecting([dest])
    } catch { problem = error.localizedDescription }
  }
}
