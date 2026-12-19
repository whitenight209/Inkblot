import AVKit
import SwiftUI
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
    if host == "youtu.be" {
      code = parts.first
    } else if [
      "www.youtube.com", "youtube.com", "m.youtube.com", "www.youtube-nocookie.com",
      "music.youtube.com",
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
    request.setValue("https://local.inkblot.native/", forHTTPHeaderField: "Referer")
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

struct TubePlayer: NSViewRepresentable {
  let request: URLRequest
  func makeNSView(context: Context) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.mediaTypesRequiringUserActionForPlayback = []
    let view = WKWebView(frame: .zero, configuration: config)
    view.load(request)
    return view
  }
  func updateNSView(_ view: WKWebView, context: Context) {}
  static func dismantleNSView(_ view: WKWebView, coordinator: ()) {
    view.stopLoading()
    view.pauseAllMediaPlayback()
  }
}

struct InlinePlayer: NSViewRepresentable {
  let url: URL
  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.controlsStyle = .inline
    view.showsFullScreenToggleButton = true
    view.player = AVPlayer(url: url)
    view.player?.play()
    return view
  }
  func updateNSView(_ view: AVPlayerView, context: Context) {}
  static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
    view.player?.pause()
    view.player = nil
  }
}

final class Playback: ObservableObject { @Published var playing = false }
struct EmbedCard: View {
  let item: Embed
  var edit: (() -> Void)?
  var outline: [OutlineEntry] = []
  var jump: ((Int) -> Void)?
  var disclose: ((Bool) -> Void)?
  @ObservedObject var playback = Playback()
  @State private var poster: CGImage?
  var body: some View {
    if item.kind.extra {
      ExtraCard(item: item, edit: edit, outline: outline, jump: jump, disclose: disclose)
    } else {
      mediaBody
    }
  }
  private var mediaBody: some View {
    VStack(spacing: 0) {
      HStack(spacing: 7) {
        Image(systemName: item.kind.symbol).foregroundStyle(
          item.kind == .youtube ? Color.red : .accentColor)
        if let url = Embed.web(item.address) {
          Button {
            NSWorkspace.shared.open(url)
          } label: {
            VStack(alignment: .leading, spacing: 2) {
              Text(item.title.isEmpty ? item.address : item.title).fontWeight(.semibold)
              Text(url.host ?? "").font(.caption).foregroundStyle(.secondary)
            }.lineLimit(1)
            Image(systemName: "arrow.up.right")
          }.buttonStyle(.plain).help(item.address)
        } else {
          Text(item.title).fontWeight(.semibold).lineLimit(1)
        }
        Spacer()
        if playback.playing { Button("닫기") { playback.playing = false }.controlSize(.small) }
        if let edit {
          Button("편집", systemImage: "pencil", action: edit).labelStyle(.iconOnly).help("편집 또는 제거")
        }
      }.padding(.horizontal, 12).frame(height: item.kind == .link ? 62 : 42)
      if let grid = item.grid {
        ScrollView([.horizontal, .vertical]) { GridCanvas(grid: grid).padding(.horizontal, 6) }
      } else if item.kind != .link {
        ZStack {
          Color.black
          if playback.playing {
            if item.kind == .youtube, let request = item.playerRequest {
              TubePlayer(request: request)
            } else if let url = ClipStore.resolve(item.address, in: ClipStore.folder) {
              InlinePlayer(url: url)
            } else {
              Text("동영상 파일을 찾지 못했습니다.").foregroundStyle(.white)
            }
          } else {
            if let poster {
              GeometryReader { geo in
                Image(decorative: poster, scale: 1).resizable().scaledToFit().frame(
                  width: geo.size.width, height: geo.size.height
                ).opacity(0.7)
              }
            }
            Button {
              playback.playing = true
            } label: {
              VStack(spacing: 8) {
                Image(systemName: "play.circle.fill").font(.system(size: 46))
                Text(item.kind == .youtube ? "YouTube 재생" : "동영상 재생")
              }.foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
        }
      }
    }.frame(maxWidth: .infinity).frame(height: item.height - 2).background(.background)
      .clipShape(RoundedRectangle(cornerRadius: 10)).overlay(
        RoundedRectangle(cornerRadius: 10).stroke(.quaternary)
      )
      .task(id: item.address) {
        guard item.kind == .video, let url = ClipStore.resolve(item.address, in: ClipStore.folder),
          url.isFileURL
        else { return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 800, height: 450)
        poster = try? await generator.image(at: .zero).image
      }
      .onDisappear { playback.playing = false }
  }
}

struct EmbedRequest: Identifiable {
  var id = UUID()
  var item: Embed
  var existing: Bool
  var plan: PagePlan?
  var save: (Embed?) -> Void
}
struct EmbedPanel: View {
  let request: EmbedRequest
  @State var draft: Embed
  // Code has no sibling preview. Keep keystrokes local to the sheet until
  // Apply, avoiding a SwiftUI rebuild of the whole panel for every key.
  private final class CodeBuffer { var value: String? }
  @State private var codeBuffer = CodeBuffer()
  var pages: [Note] = []
  var createPage: ((String) throws -> Void)?
  @State private var newPage = false
  @State private var pageName = ""
  @State private var picked: URL?
  @State private var problem = ""
  @State private var busy = false
  @Environment(\.dismiss) var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label(draft.kind.rawValue, systemImage: draft.kind.symbol).font(.title2.bold())
      if draft.kind.extra {
        if draft.kind == .page && !request.existing {
          Picker("페이지", selection: $newPage) {
            Text("기존 메모 연결").tag(false)
            Text("새 메모 만들기").tag(true)
          }.pickerStyle(.segmented)
        }
        if newPage {
          TextField("새 메모 제목", text: $pageName)
          Text("현재 폴더에 초안을 만들고 본문에 연결합니다. 실행 취소는 링크만 제거합니다.").font(.caption).foregroundStyle(
            .secondary)
        } else {
          ExtraFields(
            item: $draft, picked: $picked, pages: pages,
            code: Binding(get: { codeBuffer.value ?? draft.detail }, set: { codeBuffer.value = $0 })
          )
        }
      } else if draft.kind == .grid {
        GridControls(grid: Binding(get: { draft.grid ?? ComplexGrid() }, set: { draft.grid = $0 }))
      } else {
        TextField("표시할 제목", text: $draft.title)
        if draft.kind == .video {
          HStack {
            Button("동영상 선택…") {
              let panel = NSOpenPanel()
              panel.allowedContentTypes = [
                .mpeg4Movie, .quickTimeMovie, .init(filenameExtension: "m4v")!,
              ]
              if panel.runModal() == .OK, let url = panel.url {
                picked = url
                if draft.title.isEmpty { draft.title = url.lastPathComponent }
              }
            }
            Text(picked?.lastPathComponent ?? "MP4 · MOV · M4V").lineLimit(1)
            if picked != nil { Button("선택 해제") { picked = nil } }
          }
        }
        if picked == nil {
          TextField(draft.kind == .video ? "직접 재생 가능한 동영상 URL" : "https://", text: $draft.address)
        }
      }
      if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
      HStack {
        if request.existing {
          Button("본문에서 제거", role: .destructive) {
            request.save(nil)
            dismiss()
          }
        }
        Spacer()
        if busy { ProgressView().controlSize(.small) }
        Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(newPage ? "만들고 연결" : (request.existing ? "적용" : "삽입")) { submit() }.keyboardShortcut(
          .defaultAction)
      }
    }.padding(22).frame(width: draft.kind == .grid ? 720 : (draft.kind.extra ? 510 : 465)).disabled(
      busy
    )
    .interactiveDismissDisabled()
    #if DEBUG
      .onReceive(NotificationCenter.default.publisher(for: Notification.Name("RegressionApply"))) {
        _ in
        if Session.demo != nil && CommandLine.arguments.contains("--regression") { submit() }
      }
      .task {
        if draft.kind == .page, let name = PageFixture.input {
          PageFixture.input = nil
          newPage = true
          pageName = name
          try? await Task.sleep(for: .milliseconds(350))
          if PageFixture.cancel { dismiss() } else { submit() }
          return
        }
        guard let fixture = SlashFixture.next, fixture.0.kind == draft.kind else { return }
        try? await Task.sleep(for: .milliseconds(320))
        guard !Task.isCancelled else { return }
        SlashFixture.next = nil
        draft = fixture.0
        picked = fixture.1
        submit()
      }
    #endif
  }
  func submit() {
    busy = true
    Task {
      defer { busy = false }
      do {
        if newPage {
          guard let createPage else { throw PageFailure.stale }
          try createPage(pageName)
          dismiss()
          return
        }
        if draft.kind.extra {
          if draft.kind == .code, let value = codeBuffer.value { draft.detail = value }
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
