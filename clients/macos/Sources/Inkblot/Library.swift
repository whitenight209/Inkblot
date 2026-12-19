import Combine
import Foundation

struct Folder: Codable, Identifiable, Hashable {
  var id = UUID()
  var name: String
  var parent: UUID?
}
struct Attachment: Codable, Identifiable, Hashable {
  var id = UUID()
  var name: String
  var data: Data
  var strokes: [Stroke]?
  var recognized: String?
}
enum Publication: String, Codable {
  case draft, published
  var title: String { self == .published ? "게시됨" : "편집 중" }
  var icon: String { self == .published ? "checkmark.seal.fill" : "pencil" }
  var next: Publication { self == .published ? .draft : .published }
}

struct Note: Codable, Identifiable, Hashable {
  var id = UUID()
  var folder: UUID
  var body = ""
  var created = Date()
  var updated = Date()
  var attachments = [Attachment]()
  var pinned = false
  var deleted: Date?
  // A missing key is a legacy draft. Reading it must never trigger a migration write.
  var publication: Publication? = .draft
  var status: Publication { publication ?? .draft }
  var canEdit: Bool { deleted == nil && status == .draft }
  var lines: [String] {
    body.split(whereSeparator: \.isNewline).prefix(4).map {
      let raw = String($0)
      return Embed.parse(raw)?.title ?? RichRow(raw).content.string
    }
  }
  var title: String { lines.first ?? "새로운 메모" }
  var snippet: String { lines.dropFirst().joined(separator: " ") }
  var tags: Set<String> {
    Set(
      body.split(whereSeparator: \.isWhitespace).compactMap {
        guard $0.first == "#", $0.count > 1,
          $0.dropFirst().allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" })
        else { return nil }
        return String($0.dropFirst())
      })
  }
}
enum Scope: Hashable {
  case all
  case smart(UUID)
  case folder(UUID)
  case tag(String)
  case trash
}
struct Smart: Equatable, Codable, Identifiable {
  var id = UUID()
  var name: String
  var query: String
  var conditions: [Criterion]?
  var any: Bool?
}
struct Library: Codable {
  var smart = [Smart]()
  var version = 1
  var folders = [Folder(name: "메모")]
  var notes = [Note]()
  func matches(_ scope: Scope, query: String = "", alphabetical: Bool = false) -> [Note] {
    let words = query.split(whereSeparator: \.isWhitespace)
    return notes.filter { note in
      if (scope == .trash) != (note.deleted != nil) { return false }
      if !words.isEmpty {
        return words.allSatisfy { note.searchable.localizedStandardContains(String($0)) }
      }
      switch scope {
      case .smart(let id):
        return smart.first(where: { $0.id == id })?.matches(note) ?? false
      case .folder(let id): return note.folder == id
      case .tag(let tag): return note.tags.contains(tag)
      default: return true
      }
    }.sorted { a, b in
      if let x = a.deleted, let y = b.deleted { return x > y }
      if a.pinned != b.pinned { return a.pinned }
      if alphabetical { return a.title.localizedStandardCompare(b.title) == .orderedAscending }
      return a.updated > b.updated
    }
  }
  mutating func removeFolder(_ id: UUID) {
    guard let home = folders.first?.id, home != id else { return }
    for i in notes.indices where notes[i].folder == id { notes[i].folder = home }
    let parent = folders.first { $0.id == id }?.parent
    for i in folders.indices where folders[i].parent == id { folders[i].parent = parent }
    folders.removeAll { $0.id == id }
  }
  static func read(_ url: URL) throws -> Library {
    if !FileManager.default.fileExists(atPath: url.path) { return Library() }
    let db = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    let ids = Set(db.folders.map(\.id))
    guard db.validTree, db.version == 1, !ids.isEmpty, ids.count == db.folders.count,
      Set(db.notes.map(\.id)).count == db.notes.count,
      db.notes.allSatisfy({ ids.contains($0.folder) })
    else { throw CocoaError(.fileReadCorruptFile) }
    return db
  }
  func write(_ url: URL) throws {
    let data = try JSONEncoder().encode(self)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
  }
}

@MainActor final class Store: ObservableObject {
  @Published var db = Library() { didSet { schedule() } }
  @Published var error = ""
  @Published var dirty = false
  private var ready = false
  private var pending: Task<Void, Never>?
  let url: URL
  var loaded: Bool { ready }
  init(url: URL) {
    self.url = url
    do {
      db = try Library.read(url)
      ready = true
    } catch { self.error = "보관함을 열 수 없습니다. 원본을 유지합니다. \(error.localizedDescription)" }
  }
  @discardableResult func editContent(_ id: UUID, change: (inout Note) -> Void) -> Bool {
    guard ready, let i = db.notes.firstIndex(where: { $0.id == id }), db.notes[i].canEdit else {
      return false
    }
    change(&db.notes[i])
    return true
  }

  // Include any pending edits in the same atomic write as the status. A failed
  // write leaves both the visible state and the autosave queue intact.
  @discardableResult func transition(_ id: UUID, from expected: Publication) throws -> Bool {
    guard ready, let i = db.notes.firstIndex(where: { $0.id == id }),
      db.notes[i].deleted == nil, db.notes[i].status == expected
    else { return false }
    var next = db
    next.notes[i].publication = expected.next
    try next.write(url)
    db = next
    pending?.cancel()
    dirty = false
    error = ""
    return true
  }
  func linkNewPage(parent: UUID, title: String, plan: PagePlan) throws -> Embed {
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, !name.contains(where: { $0.isNewline }) else { throw PageFailure.title }
    guard ready, let i = db.notes.firstIndex(where: { $0.id == parent }), db.notes[i].canEdit,
      db.notes[i].body.utf8.elementsEqual(plan.original.utf8)
    else { throw PageFailure.stale }
    let child = Note(folder: db.notes[i].folder, body: "# " + name + "\n")
    let link = Embed(kind: .page, title: name, address: child.id.uuidString)
    guard let body = plan.project(link),
      Block.parse(body).contains(where: { $0.kind == .embed && $0.source == link.source })
    else { throw PageFailure.stale }
    var next = db
    next.notes[i].body = body
    next.notes[i].updated = Date()
    next.notes.append(child)
    try next.write(url)
    db = next
    pending?.cancel()
    dirty = false
    error = ""
    return link
  }
  func schedule() {
    guard ready else { return }
    dirty = true
    pending?.cancel()
    pending = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
      self?.save()
    }
  }
  func save() {
    guard ready, dirty else { return }
    do {
      try db.write(url)
      dirty = false
      error = ""
    } catch { self.error = "저장 실패 · \(error.localizedDescription)" }
  }
}
