import Combine
import Foundation

struct Folder: Codable, Identifiable, Hashable {
  var id = UUID()
  var name: String
  var parent: UUID?
  var defaultTags: [String]?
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
  var document: DocumentNode
  init(id: UUID = UUID(), folder: UUID, body: String = "", created: Date = Date(),
       updated: Date = Date(), attachments: [Attachment] = [], pinned: Bool = false,
       deleted: Date? = nil, publication: Publication? = .draft) {
    self.id = id
    self.folder = folder
    self.document = DocumentNode.importing(body)
    self.created = created
    self.updated = updated
    self.attachments = attachments
    self.pinned = pinned
    self.deleted = deleted
    self.publication = publication
  }
  // Only import/export and the demo fixtures need Markdown.
  var body: String {
    get { (try? documentMarkdown(document: document.json)) ?? document.plain }
    set { document = DocumentNode.importing(newValue) }
  }
  var created = Date()
  var updated = Date()
  var attachments = [Attachment]()
  var pinned = false
  var deleted: Date?
  // A missing key is a legacy draft. Reading it must never trigger a migration write.
  var publication: Publication? = .draft
  func applying(_ command: NoteCommand, folder: UUID? = nil) throws -> Note {
    let source = String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
    let updated = try changeNote(note: source, command: command, folder: folder?.uuidString)
    return try JSONDecoder().decode(Note.self, from: Data(updated.utf8))
  }

  var status: Publication { publication ?? .draft }
  var canEdit: Bool { deleted == nil && status == .draft }
  var lines: [String] {
    document.plain.split(maxSplits: 4, whereSeparator: \.isNewline).prefix(4).map(String.init)
  }
  var title: String { lines.first ?? "새로운 메모" }
  var snippet: String { lines.dropFirst().joined(separator: " ") }
  var assignedTags: [String]?
  var tags: Set<String> {
    // Skip ordinary words without allocating an array of every token.
    var tags = Set(assignedTags ?? [])
    let body = document.plain
    var bytes = body.utf8[...]
    while let offset = bytes.firstIndex(of: 0x23) {
      bytes = bytes[bytes.index(after: offset)...]
      guard let hash = offset.samePosition(in: body), body[hash] == "#",
        hash == body.startIndex || body[body.index(before: hash)].isWhitespace
      else { continue }
      let word = body[body.index(after: hash)...].prefix { !$0.isWhitespace }
      if !word.isEmpty && word.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" })
      {
        tags.insert(String(word))
      }
    }
    return tags
  }
}
enum Scope: Hashable {
  case all
  case trash
  case folder(UUID)
  case tag(String)
  case tags(Set<String>, any: Bool)

  var selectedTags: Set<String> {
    switch self {
    case .tag(let tag): [tag]
    case .tags(let tags, _): tags
    default: []
    }
  }
  var matchesAny: Bool {
    if case .tags(_, let any) = self { return any }
    return false
  }
  func matchesTags(_ available: Set<String>) -> Bool {
    matchesAny ? !selectedTags.isDisjoint(with: available) : selectedTags.isSubset(of: available)
  }
}
struct Library: Codable, Equatable {
  // Only the v2 compatibility field remains. Former saved searches become
  // ordinary folders, with no implied ownership of matching notes.
  private enum CodingKeys: String, CodingKey { case version, folders, notes, smart }
  init() {}
  init(from decoder: Decoder) throws {
    let data = try decoder.container(keyedBy: CodingKeys.self)
    version = try data.decode(Int.self, forKey: .version)
    folders = try data.decode([Folder].self, forKey: .folders)
    guard !folders.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    let legacy = try data.decodeIfPresent([Folder].self, forKey: .smart) ?? []
    folders += legacy.map { Folder(id: $0.id, name: $0.name) }
    notes = try data.decode([Note].self, forKey: .notes)
  }
  func encode(to encoder: Encoder) throws {
    var data = encoder.container(keyedBy: CodingKeys.self)
    try data.encode(version, forKey: .version)
    try data.encode(folders, forKey: .folders)
    try data.encode(notes, forKey: .notes)
    try data.encode([Folder](), forKey: .smart)
  }
  var version = 2
  var folders = [Folder(name: "메모")]
  var notes = [Note]()
  func newNote(in folder: UUID, body: String = "", extra: [String] = []) throws -> Note {
    let tree = folders.map {
      TagFolder(id: $0.id.uuidString, parent: $0.parent?.uuidString, defaults: $0.defaultTags ?? [])
    }
    let raw = try createTaggedNote(folder: folder.uuidString, body: body, folders: tree, extra: extra)
    return try JSONDecoder().decode(Note.self, from: Data(raw.utf8))
  }
  func matches(_ scope: Scope, query: String = "", alphabetical: Bool = false) -> [Note] {
    let words = query.split(whereSeparator: \.isWhitespace)
    let filtered = notes.filter { note in
      if (scope == .trash) != (note.deleted != nil) { return false }
      if !words.isEmpty {
        let text = note.searchable
        return words.allSatisfy { text.localizedStandardContains(String($0)) }
      }
      switch scope {
      case .folder(let id): return note.folder == id
      case .tag, .tags: return scope.matchesTags(note.tags)
      default: return true
      }
    }
    return Self.ordered(filtered, alphabetical: alphabetical)
  }
  static func ordered(_ notes: [Note], alphabetical: Bool) -> [Note] {
    var titles = [UUID: String]()
    if alphabetical {
      for n in notes where n.deleted == nil { titles[n.id] = n.title }
    }
    return notes.sorted { a, b in
      if let x = a.deleted, let y = b.deleted { return x > y }
      if a.pinned != b.pinned { return a.pinned }
      if alphabetical {
        return (titles[a.id] ?? a.title).localizedStandardCompare(titles[b.id] ?? b.title)
          == .orderedAscending
      }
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
  func coreJSON() throws -> String {
    String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
  }
  static func fromCore(_ json: String) throws -> Library {
    try JSONDecoder().decode(Self.self, from: Data(json.utf8)).checked()
  }
  static func read(_ url: URL) throws -> Library {
    if url.pathExtension == "db" {
      let fm = FileManager.default
      if fm.fileExists(atPath: url.path) { return try fromCore(loadLibrary(path: url.path)) }
      return Library()
    }
    if !FileManager.default.fileExists(atPath: url.path) { return Library() }
    let db = try JSONDecoder().decode(
      Self.self, from: Data(contentsOf: url, options: .mappedIfSafe))
    return try db.checked()
  }
  func checked() throws -> Library {
    let db = self
    let ids = Set(db.folders.map(\.id))
    guard db.validTree, db.version == 2, !ids.isEmpty, ids.count == db.folders.count,
      Set(db.notes.map(\.id)).count == db.notes.count,
      db.notes.allSatisfy({ ids.contains($0.folder) })
    else { throw CocoaError(.fileReadCorruptFile) }
    return db
  }
  func write(_ url: URL) throws {
    if url.pathExtension == "db" {
      let fm = FileManager.default
      try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      if fm.fileExists(atPath: url.path) {
        try saveLibrary(path: url.path, library: coreJSON(), state: nil)
      } else {
        let tmp = url.deletingLastPathComponent().appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: tmp) }
        try saveLibrary(path: tmp.path, library: coreJSON(), state: nil)
        guard try Library.fromCore(loadLibrary(path: tmp.path)) == self else {
          throw CocoaError(.fileWriteUnknown)
        }
        try fm.moveItem(at: tmp, to: url)
      }
      return
    }
    let data = try JSONEncoder().encode(self)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
  }
}

@MainActor final class Store: ObservableObject {
  private let index: NoteListIndex
  var listings: NoteListIndex {
    index.refresh(db)
    return index
  }
  @Published var db = Library() {
    didSet {
      index.invalidate()
      schedule()
    }
  }
  @Published var error = ""
  @Published var dirty = false
  private var ready = false
  private var pending: Task<Void, Never>?
  // Every writer to this file shares one queue. Explicit saves (including
  // quit), publication and page creation must finish before returning.
  private let writer = DispatchQueue(label: "local.inkblot.library-writes", qos: .utility)
  private(set) var revision: UInt64 = 0
  let url: URL
  var loaded: Bool { ready }
  convenience init(url: URL) {
    self.init(url: url, result: Result { try Library.read(url) })
  }
  static func open(_ url: URL) async -> Store {
    let initial = await Task.detached(priority: .userInitiated) {
      let result = Result { try Library.read(url) }
      let index = NoteListIndex()
      if case .success(let db) = result {
        index.refresh(db)
        _ = index.results(.all, query: "", alphabetical: false)
      }
      return (result, index)
    }.value
    return Store(url: url, result: initial.0, index: initial.1)
  }
  private init(url: URL, result: Result<Library, Error>, index: NoteListIndex = NoteListIndex()) {
    self.index = index
    self.url = url
    do {
      db = try result.get()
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
    next.notes[i] = try next.notes[i].applying(expected == .draft ? .publish : .draft)
    try writer.sync { try next.write(url) }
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
    let child = try db.newNote(in: db.notes[i].folder, body: "# " + name + "\n")
    let link = Embed(kind: .page, title: name, address: child.id.uuidString)
    guard let body = plan.project(link),
      Block.parse(body).contains(where: { $0.kind == .embed && $0.source == link.source })
    else { throw PageFailure.stale }
    var next = db
    next.notes[i].body = body
    next.notes[i].updated = Date()
    next.notes.append(child)
    try writer.sync { try next.write(url) }
    db = next
    pending?.cancel()
    dirty = false
    error = ""
    return link
  }
  func schedule() {
    guard ready else { return }
    revision &+= 1
    if !dirty { dirty = true }
    pending?.cancel()
    pending = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
      self?.autosave()
    }
  }
  func autosave() {
    guard ready, dirty else { return }
    let snapshot = db
    let destination = url
    let token = revision
    writer.async { [weak self] in
      let result = Result { try snapshot.write(destination) }
      DispatchQueue.main.async { [weak self] in
        guard let self, revision == token else { return }
        switch result {
        case .success:
          dirty = false
          error = ""
        case .failure(let failure): error = "저장 실패 · \(failure.localizedDescription)"
        }
      }
    }
  }
  func save() {
    guard ready, dirty else { return }
    pending?.cancel()
    revision &+= 1
    let snapshot = db
    let destination = url
    do {
      try writer.sync { try snapshot.write(destination) }
      dirty = false
      error = ""
    } catch { self.error = "저장 실패 · \(error.localizedDescription)" }
  }
}
