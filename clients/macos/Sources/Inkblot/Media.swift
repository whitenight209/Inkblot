import ImageIO
import SwiftUI
import Vision

enum OCR {
  static func read(_ data: Data) async throws -> String {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      CGImageSourceGetCount(source) > 0, CGImageSourceCopyPropertiesAtIndex(source, 0, nil) != nil
    else { throw CocoaError(.fileReadCorruptFile) }
    if #available(macOS 15, *) {
      var request = RecognizeTextRequest()
      request.recognitionLevel = .accurate
      request.recognitionLanguages = [
        Locale.Language(identifier: "ko-KR"), Locale.Language(identifier: "en-US"),
      ]
      return try await request.perform(on: data).compactMap { $0.topCandidates(1).first?.string }
        .joined(separator: "\n")
    }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["ko-KR", "en-US"]
    try VNImageRequestHandler(data: data).perform([request])
    return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(
      separator: "\n")
  }
}
struct Stroke: Codable, Hashable {
  enum Ink: String, CaseIterable, Codable {
    case black = "검정"
    case blue = "파랑"
    case red = "빨강"
    case green = "초록"
    case eraser = "지우개"
    var color: Color {
      switch self {
      case .black: .black
      case .blue: .blue
      case .red: .red
      case .green: .green
      case .eraser: .white
      }
    }
  }
  var ink: Ink
  var width: CGFloat
  var points: [CGPoint]
}
struct Paper: View {
  let strokes: [Stroke]
  var body: some View {
    Canvas { context, _ in
      for s in strokes {
        guard let p = s.points.first else { continue }
        if s.points.count == 1 {
          context.fill(
            Path(
              ellipseIn: CGRect(
                x: p.x - s.width / 2, y: p.y - s.width / 2, width: s.width, height: s.width)),
            with: .color(s.ink.color))
        } else {
          var path = Path()
          path.addLines(s.points)
          context.stroke(
            path, with: .color(s.ink.color),
            style: StrokeStyle(lineWidth: s.width, lineCap: .round, lineJoin: .round))
        }
      }
    }.frame(width: 640, height: 360).background(.white).clipped()
  }
  @MainActor func png() throws -> Data {
    let renderer = ImageRenderer(content: self)
    renderer.scale = 2
    guard let image = renderer.cgImage,
      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw CocoaError(.fileWriteUnknown) }
    return data
  }
}
struct MediaTarget: Identifiable {
  var id = UUID()
  let note: UUID
  var file: Attachment?
}
extension Workspace {
  func mediaPanel(_ target: MediaTarget) -> some View {
    MediaPanel(
      file: target.file, readOnly: db.notes.first(where: { $0.id == target.note })?.canEdit != true,
      strokes: target.file?.strokes ?? [], recognized: target.file?.recognized ?? ""
    ) { file, insert in
      commitMedia(target.note, file: file, insert: insert)
    }
  }
  func commitMedia(_ id: UUID, file: Attachment, insert: Bool) {
    edit(id) { note in
      guard note.deleted == nil else { return }
      if let i = note.attachments.firstIndex(where: { $0.id == file.id }) {
        note.attachments[i] = file
      } else {
        note.attachments.append(file)
      }
      if insert, let text = file.recognized, !text.isEmpty {
        note.body += (note.body.isEmpty ? "" : "\n\n") + text
      }
      note.updated = Date()
    }
  }
}
struct MediaPanel: View {
  let file: Attachment?
  let readOnly: Bool
  @State var strokes: [Stroke]
  @State var recognized: String
  let commit: (Attachment, Bool) -> Void
  @Environment(\.dismiss) var dismiss
  @State private var redo = [Stroke]()
  @State private var active: Stroke?
  @State private var ink = Stroke.Ink.black
  @State private var width: CGFloat = 4
  @State private var loading = false
  @State private var error = ""
  var drawing: Bool { file == nil || file?.strokes != nil }
  func data() throws -> Data {
    if let file, !drawing || file.strokes == strokes { return file.data }
    return try Paper(strokes: strokes).png()
  }
  func save(_ insert: Bool) {
    do {
      let bytes = try data()
      var result = file ?? Attachment(name: "스케치.png", data: bytes)
      result.data = bytes
      result.strokes = drawing ? strokes : nil
      result.recognized = recognized.isEmpty ? nil : recognized
      commit(result, insert)
      dismiss()
    } catch { self.error = error.localizedDescription }
  }
  var body: some View {
    VStack(spacing: 12) {
      HStack {
        Text(file?.name ?? "손글씨 및 스케치").font(.headline).lineLimit(1)
        Spacer()
        if drawing && !readOnly {
          Picker("펜", selection: $ink) {
            ForEach(Stroke.Ink.allCases, id: \.self) { i in Text(i.rawValue).tag(i) }
          }.frame(width: 116)
          Slider(value: $width, in: 1...24).frame(width: 96).accessibilityLabel("펜 굵기")
          Button("실행 취소", systemImage: "arrow.uturn.backward") {
            if let last = strokes.popLast() { redo.append(last) }
          }.disabled(strokes.isEmpty)
          Button("다시 실행", systemImage: "arrow.uturn.forward") {
            if let last = redo.popLast() { strokes.append(last) }
          }.disabled(redo.isEmpty)
        }
      }.labelStyle(.iconOnly).disabled(loading)
      if drawing {
        Paper(strokes: strokes + (active.map { [$0] } ?? [])).contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 0).onChanged { event in
              if active == nil {
                active = Stroke(ink: ink, width: ink == .eraser ? width * 3 : width, points: [])
              }
              active?.points.append(event.location)
            }.onEnded { _ in
              if let active {
                strokes.append(active)
                redo.removeAll()
              }
              active = nil
            }
          ).allowsHitTesting(!readOnly && !loading)
          .onChange(of: strokes) { _, _ in recognized = "" }
          .border(.quaternary)
      } else if let file, let image = NSImage(data: file.data) {
        Image(nsImage: image).resizable().scaledToFit().frame(width: 640, height: 360)
      }
      if !error.isEmpty { Text(error).foregroundStyle(.red) }
      if !recognized.isEmpty || !readOnly {
        TextEditor(text: $recognized).font(.body).frame(height: 74).disabled(readOnly || loading)
          .overlay(alignment: .topLeading) {
            if recognized.isEmpty {
              Text("이미지에서 인식한 텍스트").foregroundStyle(.secondary).padding(5).allowsHitTesting(false)
            }
          }
      }
      HStack {
        Button(readOnly ? "닫기" : "취소") { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        if !readOnly {
          if loading { ProgressView().controlSize(.small) }
          Button("텍스트 인식", systemImage: "text.viewfinder") {
            loading = true
            error = ""
            Task {
              defer { loading = false }
              do {
                let text = try await OCR.read(data())
                if text.isEmpty { error = "인식한 텍스트가 없습니다." } else { recognized = text }
              } catch { self.error = error.localizedDescription }
            }
          }.disabled(loading || (drawing && strokes.isEmpty))
          Button("본문에 추가") { save(true) }.disabled(recognized.isEmpty || loading)
          Button("저장") { save(false) }.keyboardShortcut(.defaultAction).disabled(
            loading || (drawing && strokes.isEmpty))
        }
      }
    }.padding(20).frame(width: 680).interactiveDismissDisabled()
  }
}
