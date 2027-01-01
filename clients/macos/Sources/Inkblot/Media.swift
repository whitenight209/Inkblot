import AppKit
import ImageIO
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
    var color: NSColor {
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
struct MediaTarget: Identifiable {
  var id = UUID()
  let note: UUID
  var file: Attachment?
}
extension Workspace {
  func mediaPanel(_ target: MediaTarget) -> MediaPanel {
    MediaPanel(
      file: target.file, readOnly: db.notes.first(where: { $0.id == target.note })?.canEdit != true,
      strokes: target.file?.strokes ?? [], recognized: target.file?.recognized ?? ""
    ) { [self] file, insert in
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
        do {
          let editor = try TreeEditor(document: note.document.json)
          let before = try editor.snapshot().text
          let after = before + (before.isEmpty ? "" : "\n\n") + text
          let frame = try editor.input(text: after, caret: UInt32(after.utf16.count))
          note.document = try DocumentNode.decode(frame.document)
        } catch { message = "인식한 텍스트를 삽입하지 못했습니다." }
      }
      note.updated = Date()
    }
  }
}
struct Paper {
  let strokes: [Stroke]
  func paint(_ context: CGContext) {
    context.setFillColor(NSColor.white.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: 640, height: 360))
    context.setLineCap(.round)
    context.setLineJoin(.round)
    for s in strokes {
      guard let p = s.points.first else { continue }
      if s.points.count == 1 {
        context.setFillColor(s.ink.color.cgColor)
        context.fillEllipse(
          in: CGRect(x: p.x - s.width / 2, y: p.y - s.width / 2, width: s.width, height: s.width))
      } else {
        context.setStrokeColor(s.ink.color.cgColor)
        context.setLineWidth(s.width)
        context.addLines(between: s.points)
        context.strokePath()
      }
    }
  }
  @MainActor func png() throws -> Data {
    guard
      let c = CGContext(
        data: nil, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw CocoaError(.fileWriteUnknown) }
    c.translateBy(x: 0, y: 720)
    c.scaleBy(x: 2, y: -2)
    paint(c)
    guard let image = c.makeImage(),
      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw CocoaError(.fileWriteUnknown) }
    return data
  }
}
final class Sketch: FlippedView {
  var strokes = [Stroke]() { didSet { needsDisplay = true } }
  var redoList = [Stroke]()
  var ink = Stroke.Ink.black
  var pen = NSSlider(value: 3, minValue: 1, maxValue: 24, target: nil, action: nil)
  var editable = false
  var changed: (() -> Void)?
  override func draw(_ dirty: NSRect) {
    if let c = NSGraphicsContext.current?.cgContext { Paper(strokes: strokes).paint(c) }
    NSColor.separatorColor.setStroke()
    NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
  }
  override func mouseDown(with event: NSEvent) {
    guard editable else { return }
    redoList.removeAll()
    strokes.append(
      Stroke(
        ink: ink, width: pen.doubleValue * (ink == .eraser ? 3 : 1),
        points: [convert(event.locationInWindow, from: nil)]))
    changed?()
  }
  override func mouseDragged(with event: NSEvent) {
    if editable && !strokes.isEmpty {
      strokes[strokes.count - 1].points.append(convert(event.locationInWindow, from: nil))
    }
  }
}
final class MediaPanel: FormPanel {
  let file: Attachment?
  let commit: (Attachment, Bool) -> Void
  let sketch = Sketch()
  let result = NSTextView.scrollableTextView()
  var recognized: NSTextView { result.documentView as! NSTextView }
  var drawing: Bool { file == nil || file?.strokes != nil }
  init(
    file: Attachment?, readOnly: Bool, strokes: [Stroke], recognized: String,
    commit: @escaping (Attachment, Bool) -> Void
  ) {
    self.file = file
    self.commit = commit
    super.init(file?.name ?? "손글씨 및 스케치", 640)
    sketch.strokes = strokes
    sketch.editable = !readOnly
    sketch.changed = { [weak self] in self?.recognized.string = "" }
    if drawing {
      if !readOnly {
        let ink = Choice(Stroke.Ink.allCases.map { $0.rawValue })
        ink.setAccessibilityLabel("펜 색상")
        sketch.pen.setAccessibilityLabel("펜 굵기")
        sketch.pen.toolTip = "펜 굵기"
        ink.change = { [weak self] in self?.sketch.ink = Stroke.Ink.allCases[$0] }
        row([
          ink, sketch.pen,
          ClickButton("실행 취소") { [weak sketch] in
            if let s = sketch?.strokes.popLast() {
              sketch?.redoList.append(s)
              sketch?.changed?()
            }
          },
          ClickButton("다시 실행") { [weak sketch] in
            if let s = sketch?.redoList.popLast() {
              sketch?.strokes.append(s)
              sketch?.changed?()
            }
          },
        ])
      }
      add(sketch, 360)
    } else if let file, let image = NSImage(data: file.data) {
      add(NSImageView(image: image), 360)
    }
    self.recognized.isRichText = false
    self.recognized.string = recognized
    self.recognized.isEditable = !readOnly
    self.recognized.setAccessibilityLabel("이미지에서 인식한 텍스트")
    result.borderType = .bezelBorder
    result.autohidesScrollers = true
    result.useSmallScrollers()
    self.recognized.textContainerInset = NSSize(width: 4, height: 5)
    self.recognized.font = .systemFont(ofSize: 13)
    let caption = NSTextField(labelWithString: "인식된 텍스트")
    caption.textColor = .secondaryLabelColor
    caption.font = .systemFont(ofSize: 12, weight: .medium)
    add(caption, 16)
    add(result, 74)
    if readOnly {
      accept.isHidden = true
      cancel.title = "닫기"
      finish()
      return
    }
    accept.title = "저장"
    accept.handler = { [weak self] in self?.save(false) }
    finish([
      ClickButton("텍스트 인식") { [weak self] in self?.recognize() },
      ClickButton("본문에 추가") { [weak self] in self?.save(true) },
    ])
  }
  func bytes() throws -> Data {
    if let file, !drawing || file.strokes == sketch.strokes { return file.data }
    return try Paper(strokes: sketch.strokes).png()
  }
  func recognize() {
    guard !busy else { return }
    busy = true
    recognized.isEditable = false
    sketch.editable = false
    problem = "인식 중…"
    Task {
      defer {
        busy = false
        recognized.isEditable = true
        sketch.editable = true
      }
      do {
        let text = try await OCR.read(bytes())
        problem = text.isEmpty ? "인식한 텍스트가 없습니다." : ""
        if !text.isEmpty { recognized.string = text }
      } catch { problem = error.localizedDescription }
    }
  }
  func save(_ insert: Bool) {
    guard !drawing || !sketch.strokes.isEmpty else {
      problem = "스케치를 그려 주세요."
      return
    }
    guard !insert || !recognized.string.isEmpty else {
      problem = "본문에 추가할 텍스트가 없습니다."
      return
    }
    do {
      let data = try bytes()
      var result = file ?? Attachment(name: "스케치.png", data: data)
      result.data = data
      result.strokes = drawing ? sketch.strokes : nil
      result.recognized = recognized.string.isEmpty ? nil : recognized.string
      commit(result, insert)
      dismiss()
    } catch { problem = error.localizedDescription }
  }
}
