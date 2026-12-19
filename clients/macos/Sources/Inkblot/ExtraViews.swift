import SwiftUI
import UniformTypeIdentifiers

// Code, arrows and equations must retain straight quotes and literal punctuation.
struct BlockInput: NSViewRepresentable {
  @Binding var text: String
  var language = "text"
  var readOnly = false
  func makeCoordinator() -> Coordinator { Coordinator($text) }
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = BlockTextView.scrollableTextView()
    let view = scroll.documentView as! NSTextView
    view.isRichText = false
    view.layoutManager?.allowsNonContiguousLayout = true
    view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
    view.allowsUndo = false
    view.isEditable = !readOnly
    view.isSelectable = true
    view.drawsBackground = false
    scroll.drawsBackground = false
    view.textColor = .labelColor
    view.setAccessibilityLabel(readOnly ? "코드 보기" : "블록 입력")
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.isAutomaticTextReplacementEnabled = false
    view.isAutomaticSpellingCorrectionEnabled = false
    view.textContainerInset = NSSize(width: 5, height: 6)
    view.string = text
    view.delegate = context.coordinator
    context.coordinator.view = view
    context.coordinator.language = language
    context.coordinator.refresh()
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {
    let view = scroll.documentView as! NSTextView
    context.coordinator.text = $text
    if view.hasMarkedText() { return }
    let changed = !view.string.utf8.elementsEqual(text.utf8)
    if changed {
      (view as? BlockTextView)?.resetHistory()
      view.string = text
    }
    if changed || context.coordinator.language != language {
      context.coordinator.language = language
      context.coordinator.refresh()
    }
  }
  @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
    var text: Binding<String>
    weak var view: NSTextView?
    var language = ""
    func refresh() {
      (view as? BlockTextView)?.recolor(language)
    }
    init(_ value: Binding<String>) { text = value }
    func textViewDidChangeSelection(_ note: Notification) {
      (note.object as? BlockTextView)?.selectionChanged()
    }
    func textDidChange(_ note: Notification) {
      guard let view = note.object as? NSTextView, !view.hasMarkedText() else { return }
      (view as? BlockTextView)?.remember(text.wrappedValue)
      text.wrappedValue = view.string
      refresh()
    }
  }
}
struct ExtraFields: View {
  @Binding var item: Embed
  @Binding var picked: URL?
  let pages: [Note]
  let code: Binding<String>
  var body: some View {
    if ![.code, .divider, .toc, .page].contains(item.kind) {
      TextField(item.kind == .status ? "추가 설명 (선택)" : "제목", text: $item.title)
    }
    switch item.kind {
    case .code: choices("언어", Embed.languages)
    case .callout: choices("종류", Embed.tones)
    case .status: choices("상태", Embed.stages)
    case .decision: choices("결과", ["제안", "채택", "기각", "보류"])
    case .page:
      Picker("연결할 메모", selection: $item.address) {
        Text("메모 선택").tag("")
        ForEach(pages) { n in Text(n.title + " · " + n.id.uuidString.prefix(5)).tag(n.id.uuidString)
        }
      }.onChange(of: item.address) { _, id in
        item.title = pages.first { $0.id.uuidString == id }?.title ?? ""
      }
      if pages.isEmpty { Text("다른 메모를 먼저 만들어 주세요.") }
    case .date:
      DatePicker(
        "날짜",
        selection: Binding(
          get: { Embed.calendarDate(item.option) ?? Date() },
          set: { item.option = Embed.dateString($0) }), displayedComponents: .date)
    case .file, .image:
      HStack {
        Button("선택…") {
          let panel = NSOpenPanel()
          if item.kind == .image { panel.allowedContentTypes = [.image] }
          if panel.runModal() == .OK, let url = panel.url {
            picked = url
            item.title = url.lastPathComponent
            item.option = url.lastPathComponent
          }
        }
        Text(picked?.lastPathComponent ?? item.option).lineLimit(1)
      }
    case .diagram:
      Text(
        "한 줄에 A -> B -> C 또는 A → B. 첫 줄이 flowchart LR이면 A -->|예| B 도 지원합니다. 도형·스타일·다른 Mermaid 문법은 지원하지 않습니다."
      ).font(.callout)
    case .math:
      Text("한 줄 수식 · 중첩 분수/근호, 첨자, 일부 기호. 미지원 수식은 원문으로 저장합니다.").font(.callout)
      Text(#"예) x^{12} + y_1   ·   \frac{a}{b}   ·   \sqrt{x}   ·   \pi"#)
    case .toc: Text("문서의 제목 1~6을 자동으로 모아 표시합니다.")
    case .divider: Text("가로 구분선")
    default: EmptyView()
    }
    if [.code, .callout, .toggle, .decision, .math, .diagram].contains(item.kind) {
      BlockInput(
        text: item.kind == .code ? code : $item.detail,
        language: item.kind == .code ? item.option : "text"
      ).frame(
        height: 158
      )
      .padding(6).background(.background, in: RoundedRectangle(cornerRadius: 7)).overlay(
        RoundedRectangle(cornerRadius: 7).stroke(.quaternary))
      if item.kind == .diagram {
        if let edges = FlowEdge.parse(item.detail), edges.count <= 100 {
          ScrollView([.horizontal, .vertical]) { FlowDiagram(graph: FlowLayout(edges)) }.frame(
            height: 110)
        } else {
          Text("지원하지 않는 경로입니다. 이름과 화살표를 확인하세요. 미리보기는 최대 100개 연결입니다.").foregroundStyle(.red)
        }
      }
      if item.kind == .math {
        ScrollView(.horizontal) { Formula(source: item.detail) }.frame(height: 96)
      }
    }
  }
  func choices(_ name: String, _ options: [String]) -> some View {
    Picker(name, selection: $item.option) { ForEach(options, id: \.self) { Text($0).tag($0) } }
  }
}
struct DisclosureControl: NSViewRepresentable {
  final class Button: NSButton {
    var change: (() -> Void)?
    @objc func reveal() { change?() }
  }
  let expanded: Bool
  let change: () -> Void
  func makeNSView(context: Context) -> Button {
    let control = Button()
    control.isBordered = false
    control.refusesFirstResponder = true
    control.imagePosition = .imageLeading
    control.target = control
    control.action = #selector(Button.reveal)
    return control
  }
  func updateNSView(_ control: Button, context: Context) {
    control.change = change
    control.title = expanded ? "접기" : "펼치기"
    control.image = NSImage(
      systemSymbolName: expanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
  }
}
struct ExtraCard: View {
  let item: Embed
  let edit: (() -> Void)?
  let outline: [OutlineEntry]
  let jump: ((Int) -> Void)?
  let disclose: ((Bool) -> Void)?
  @State private var expanded = false
  @State private var copied = false
  @State private var error = ""
  var tint: Color {
    switch item.option {
    case "정보", "진행 중", "제안": .blue
    case "팁", "완료", "채택": .green
    case "경고", "기각": .red
    case "검토 중": .purple
    case "보류", "예정": .secondary
    default: .orange
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        if item.kind == .divider {
          Rectangle().fill(Color.primary.opacity(0.45))
            .frame(maxWidth: .infinity).frame(height: 1.5).accessibilityLabel("구분선")
            #if DEBUG
              .background(CardProbe(label: "line"))
            #endif
        } else {
          Image(systemName: item.kind.symbol).foregroundStyle(tint)
          if item.kind == .toggle {
            DisclosureControl(expanded: expanded) {
              expanded.toggle()
              disclose?(expanded)
            }.fixedSize()
          }
          if !item.option.isEmpty && ![.file, .image].contains(item.kind) {
            Text(item.option).font(.callout.bold()).padding(.horizontal, 8).padding(.vertical, 3)
              .background(tint.opacity(0.14), in: Capsule()).foregroundStyle(tint)
          }
          Text(item.title).lineLimit(1).fontWeight(.semibold).help(item.title)
          Spacer(minLength: 0)
          actions
        }
        if let edit {
          Button("편집", systemImage: "pencil", action: edit).labelStyle(.iconOnly).help("편집 또는 제거")
        }
      }.controlSize(.small)
      if item.kind == .code {
        BlockInput(text: .constant(item.detail), language: item.option, readOnly: true)
      } else if item.displayHeight(expanded: expanded) > 70 {
        ScrollView(
          [.decision, .toggle, .callout, .toc, .image].contains(item.kind)
            ? .vertical : [.horizontal, .vertical]
        ) { content }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
    }.padding(.horizontal, 12).padding(.vertical, item.kind == .divider ? 2 : 10)
      .frame(maxWidth: .infinity).frame(height: item.displayHeight(expanded: expanded) - 2)
      .background(
        item.kind == .divider ? Color.clear : tint.opacity(0.055),
        in: RoundedRectangle(cornerRadius: 10)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 10).stroke(
          item.kind == .divider ? Color.clear : tint.opacity(0.22))
      )
      .environment(
        \.openURL,
        OpenURLAction { url in Embed.web(url.absoluteString) == nil ? .discarded : .systemAction }
      )
      #if DEBUG
        .background(CardProbe(label: item.kind == .divider ? "ruleCard" : "otherCard"))
      #endif
      .alert("파일 저장 오류", isPresented: Binding(get: { !error.isEmpty }, set: { _ in error = "" })) {
        Button("확인") {}
      } message: {
        Text(error)
      }
  }
  @ViewBuilder var actions: some View {
    if item.kind == .code {
      Button(copied ? "복사됨" : "복사", systemImage: "doc.on.doc") {
        copied = item.copyCode(to: .general)
      }
    } else if item.kind == .page, let id = UUID(uuidString: item.address) {
      Button("열기", systemImage: "arrow.right") { post(id) }
    } else if [.file, .image].contains(item.kind) {
      if let url = AssetLibrary.resolve(item.address) {
        Button("저장…") {
          let panel = NSSavePanel()
          panel.nameFieldStringValue = (item.option as NSString).lastPathComponent
          if panel.runModal() == .OK, let target = panel.url {
            do {
              try Data(contentsOf: url, options: .mappedIfSafe).write(to: target, options: .atomic)
            } catch { self.error = error.localizedDescription }
          }
        }
      } else {
        Text("파일 없음").foregroundStyle(.red)
      }
    }
  }
  @ViewBuilder var content: some View {
    switch item.kind {
    case .toc:
      VStack(alignment: .leading, spacing: 6) {
        if outline.isEmpty { Text("제목을 추가하면 목차가 표시됩니다.").foregroundStyle(.secondary) }
        ForEach(outline) { entry in
          Button(entry.title.isEmpty ? "제목 \(entry.level)" : entry.title) { jump?(entry.id) }
            .buttonStyle(.link).padding(.leading, CGFloat(entry.level - 1) * 14)
        }
      }
    case .image:
      if let url = AssetLibrary.resolve(item.address), let image = NSImage(contentsOf: url) {
        Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 216)
      }
    case .math: Formula(source: item.detail)
    case .diagram:
      if let edges = FlowEdge.parse(item.detail), edges.count <= 100 {
        FlowDiagram(graph: FlowLayout(edges))
      } else {
        Text("미지원 또는 100개 연결 초과 · 원문 표시\n" + item.detail)
      }
    default:
      Text(
        (try? AttributedString(
          markdown: item.detail, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
          ?? AttributedString(item.detail)
      ).textSelection(.enabled)
    }
  }

}

extension Embed {
  @MainActor func copyCode(to board: NSPasteboard) -> Bool {
    guard kind == .code else { return false }
    board.clearContents()
    return board.setString(detail, forType: .string)
  }
}
