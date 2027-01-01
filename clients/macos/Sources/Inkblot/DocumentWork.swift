import Foundation

// Only immutable snapshots cross this boundary. Child work is cancelled when
// its view disappears or a new request replaces it.
enum DocumentWork {
  static func run<T: Sendable>(
    priority: TaskPriority = .userInitiated, _ job: @escaping @Sendable () -> T
  ) async -> T? {
    guard !Task.isCancelled else { return nil }
    let worker = Task.detached(priority: priority) { () -> T? in
      guard !Task.isCancelled else { return nil }
      let result = job()
      return Task.isCancelled ? nil : result
    }
    return await withTaskCancellationHandler {
      let value = await worker.value
      return Task.isCancelled ? nil : value
    } onCancel: {
      worker.cancel()
    }
  }
}

// RichDocument's attributed spans are never mutated after construction.
// No NSTextView, fonts, layout manager or user bindings are shared.
struct PreparedBody: @unchecked Sendable {
  let document: RichDocument
  init(_ source: String) {
    #if DEBUG
      if CommandLine.arguments.contains("--async-only"),
        CommandLine.arguments.contains("--regression"),
        source.hasPrefix("# Group 1 - 0\n")
      {
        precondition(!Thread.isMainThread)
        Thread.sleep(forTimeInterval: 0.65)
      }
    #endif
    document = RichDocument(source, cancellable: true)
  }
}

struct PreparedPreview: Sendable {
  let source: String
  let blocks: [Block]
  let outline: [OutlineEntry]
  init(_ source: String) {
    self.source = source
    blocks = Block.parseLines(source.components(separatedBy: "\n"), cancellable: true)
    outline = Task.isCancelled ? [] : OutlineEntry.entries(blocks)
  }
}

// Swift String equality treats NFC and NFD as equal. Markdown offsets do not.
struct DocumentVersion: Equatable {
  let source: String
  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.source.utf8.elementsEqual(rhs.source.utf8)
  }
}

struct SearchRequest: Equatable {
  let query: String
  let trash: Bool
  let alphabetical: Bool
  let revision: UInt64
  var accessRevision: UInt64 = 0

  func matches(_ notes: [Note], indexed: Set<UUID> = []) -> [UUID] {
    let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
    var hits = [Note]()
    for note in notes where (note.deleted != nil) == trash {
      if Task.isCancelled { return [] }
      if indexed.contains(note.id) { hits.append(note); continue }
      let text = note.searchable
      if words.allSatisfy({ text.localizedStandardContains($0) }) { hits.append(note) }
    }
    return Library.ordered(hits, alphabetical: alphabetical).map(\.id)
  }
}

// Per-window, bounded, in-memory cache. Only the immutable projection can be
// shared; each note gets its own text view, selection and undo stack.
@MainActor final class BodyCache {
  private var entries: [PreparedBody] = []
  func lookup(_ source: String) -> RichDocument? {
    guard source.utf8.count <= 24_576 else { return nil }
    return entries.last { $0.document.source.utf8.elementsEqual(source.utf8) }?.document
  }
  func warm(_ source: String) async {
    guard !source.isEmpty, source.utf8.count <= 24_576, lookup(source) == nil else { return }
    do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
    guard let body = await DocumentWork.run(priority: .utility, { PreparedBody(source) }),
      !Task.isCancelled, body.document.rows.count <= 400, lookup(source) == nil
    else { return }
    if entries.count >= 16 { entries.removeFirst() }
    entries.append(body)
  }
}
