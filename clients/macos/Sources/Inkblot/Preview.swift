import SwiftUI

struct Block: Identifiable {
  let id: Int
  let source: String
  enum Kind { case text, code, table, embed }
  let kind: Kind
  var language: String = "text"
  static func parse(_ body: String) -> [Block] {
    parseLines(body.components(separatedBy: "\n"))
  }
  static func parseLines(_ lines: [String], cancellable: Bool = false) -> [Block] {
    var result = [Block]()
    var i = 0
    while i < lines.count {
      if cancellable && Task.isCancelled { return [] }
      let start = i
      let line = lines[i]
      i += 1
      let trim = line.drop(while: { $0 == " " })
      let fence = String(trim.prefix(while: { $0 == trim.first && ($0 == "`" || $0 == "~") }))
      if fence.count >= 3 {
        let first = i
        while i < lines.count {
          let rest = lines[i].drop(while: { $0 == " " })
          if rest.hasPrefix(fence)
            && rest.dropFirst(fence.count).allSatisfy({ $0 == fence.first || $0.isWhitespace })
          {
            break
          }
          i += 1
        }
        if i < lines.count, line.hasSuffix(" inkblot"),
          Embed.parseCode(lines[start...i].joined(separator: "\n")) != nil
        {
          result.append(
            Block(id: start, source: lines[start...i].joined(separator: "\n"), kind: .embed))
        } else {
          result.append(
            Block(
              id: start, source: lines[first..<i].joined(separator: "\n"), kind: .code,
              language: String(
                trim.dropFirst(fence.count).split(whereSeparator: { $0.isWhitespace }).first
                  ?? "text"
              ).lowercased()))
        }
        i += 1
      } else if Embed.parse(line) != nil {
        result.append(Block(id: start, source: line, kind: .embed))
      } else if line.contains("|"), i < lines.count, lines[i].contains("---"),
        lines[i].contains("|"), lines[i].allSatisfy({ " -:|".contains($0) })
      {
        i += 1
        var rows = [line]
        while i < lines.count && lines[i].contains("|") && Embed.parse(lines[i]) == nil {
          rows.append(lines[i])
          i += 1
        }
        result.append(Block(id: start, source: rows.joined(separator: "\n"), kind: .table))
      } else {
        result.append(Block(id: start, source: line, kind: .text))
      }
    }
    return result
  }
}
struct Preview: View {
  @Binding var text: String
  let size: CGFloat
  let locked: Bool
  @State private var prepared: PreparedPreview?
  @State private var displayedProgress = false
  var body: some View {
    let source = text
    Group {
      if displayedProgress, let prepared {
        PreviewContent(text: $text, size: size, locked: locked, prepared: prepared)
          .disabled(!prepared.source.utf8.elementsEqual(source.utf8))
      } else {
        PreviewOpeningIndicator { displayedProgress = true }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .task(id: DocumentVersion(source: source)) {
      if prepared != nil && !locked {
        do { try await Task.sleep(for: .milliseconds(55)) } catch { return }
      }
      guard let result = await DocumentWork.run({ PreparedPreview(source) }),
        !Task.isCancelled, text.utf8.elementsEqual(source.utf8)
      else { return }
      prepared = result
    }
  }
}

private struct PreviewContent: View {
  @Binding var text: String
  let size: CGFloat
  let locked: Bool
  let prepared: PreparedPreview
  @State private var editing: Block?
  var body: some View {
    ScrollViewReader { proxy in
      let blocks = prepared.blocks
      let outline = prepared.outline
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 6) {
          ForEach(blocks) { block in
            switch block.kind {
            case .code:
              BlockInput(text: .constant(block.source), language: block.language, readOnly: true)
                .frame(
                  height: min(320, CGFloat(1 + block.source.filter { $0 == "\n" }.count) * 21 + 22)
                )
                .padding(6).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            case .embed:
              if let item = Embed.parse(block.source) {
                PreviewEmbed(
                  item: item, locked: locked, outline: outline,
                  jump: { proxy.scrollTo($0, anchor: .top) }
                ).id(block.source)
              }
            case .table:
              let rows = MarkdownTable(block).cells
              if !locked {
                Button("표 편집", systemImage: "tablecells") { editing = block }.controlSize(.small)
              }
              ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 1, verticalSpacing: 1) {
                  ForEach(rows.indices, id: \.self) { row in
                    GridRow {
                      let cells = rows[row]
                      ForEach(cells.indices, id: \.self) { col in
                        inline(cells[col]).fontWeight(row == 0 ? .bold : .regular).padding(7).frame(
                          maxWidth: .infinity, alignment: .leading
                        ).background(.background)
                      }
                    }
                  }
                }.padding(1).background(.quaternary)
              }
              #if DEBUG
                .onAppear { if locked { PublicationProbe.table = true } }
              #endif
            case .text: render(block).id(block.id)
            }
          }
        }.font(.system(size: size)).textSelection(.enabled).padding(.horizontal, 26).padding(
          .vertical, 10)
      }
    }.sheet(item: $editing) { block in
      let lines = text.components(separatedBy: "\n")
      let separator = lines.indices.contains(block.id + 1) ? lines[block.id + 1] : ""
      TableEditor(text: $text, block: block, table: MarkdownTable(block, separator: separator))
    }.environment(
      \.openURL,
      OpenURLAction { url in
        ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "")
          ? .systemAction : .discarded
      })
  }
  func inline(_ line: String) -> Text {
    var result = AttributedString()
    var rest = line[...]
    func parse(_ s: Substring) -> AttributedString {
      (try? AttributedString(
        markdown: String(s), options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
        ?? AttributedString(String(s))
    }
    while let match = rest.firstMatch(of: /<u>(.+?)<\/u>|==(.+?)==/) {
      result += parse(rest[..<match.range.lowerBound])
      var part = parse(match.1 ?? match.2 ?? "")
      if match.1 != nil {
        part.underlineStyle = .single
      } else {
        part.backgroundColor = .yellow.opacity(0.45)
      }
      result += part
      rest = rest[match.range.upperBound...]
    }
    result += parse(rest)
    return Text(result)
  }
  @ViewBuilder func render(_ block: Block) -> some View {
    let s = block.source
    if let m = s.firstMatch(of: /^\s*[-*+] \[([ xX])\] ?(.*)$/) {
      let done = m.1 != " "
      HStack(alignment: .firstTextBaseline, spacing: 7) {
        Button {
          text = Markdown.toggled(text, index: block.id)
        } label: {
          Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(
            done ? Color.accentColor : .secondary
          ).font(.system(size: size + 3))
        }.buttonStyle(.plain).disabled(locked).accessibilityLabel(done ? "완료 취소" : "완료")
          #if DEBUG
            .onAppear { if locked { PublicationProbe.checklist = true } }
          #endif
        inline(String(m.2)).foregroundStyle(done ? .secondary : .primary)
      }
    } else if let m = s.firstMatch(of: /^(#{1,6}) (.*)$/) {
      inline(String(m.2)).font(
        .system(size: size + Heading.sizes[m.1.count - 1], weight: .bold))
    } else if s.hasPrefix("> ") {
      HStack {
        Capsule().fill(.secondary).frame(width: 3)
        inline(String(s.dropFirst(2))).foregroundStyle(.secondary)
      }
    } else if s == "---" {
      Divider()
    } else if s.hasPrefix("- ") || s.hasPrefix("* ") || s.hasPrefix("+ ") {
      inline("•  " + s.dropFirst(2))
    } else if block.id == 0 && s.first?.isLetter == true {
      inline(s).font(.system(size: size + 10, weight: .bold))
    } else {
      inline(s.isEmpty ? " " : s)
    }
  }
}

private struct PreviewEmbed: View {
  let item: Embed
  let locked: Bool
  let outline: [OutlineEntry]
  let jump: (Int) -> Void
  @StateObject private var playback = Playback()
  var body: some View {
    EmbedCard(item: item, outline: outline, jump: jump, playback: playback)
      #if DEBUG
        .onAppear {
          if locked {
            PublicationProbe.mounted.insert(item.kind)
            if item.kind == .video { PublicationProbe.video = playback }
          }
        }
      #endif
  }
}
