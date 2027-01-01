import AppKit

struct DocumentNode: Codable, Hashable {
  struct Attributes: Codable, Hashable {
    var level: Int?
    var checked: Bool?
    var depth: Int?
    var start: Int?
    var language: String?
    var href: String?
    var display: String?
  }
  var type: String
  var content: [DocumentNode]?
  var marks: [DocumentNode]?
  var text: String?
  var attrs: Attributes?

  var json: String { String(decoding: try! JSONEncoder().encode(self), as: UTF8.self) }
  static func decode(_ json: String) throws -> Self {
    try JSONDecoder().decode(Self.self, from: Data(json.utf8))
  }
  static func importing(_ source: String) -> Self {
    try! decode(markdownDocument(source: source))
  }
  var plain: String { (try? documentText(document: json)) ?? "" }
}

extension Delegate {
  static func prepareLibrary(_ root: URL) throws -> Bool {
    let fm = FileManager.default
    let db = root.appending(path: "inkblot-v2.db")
    if fm.fileExists(atPath: db.path) { return true }
    let old = ["Library.json", "inkblot.db", "inkblot.db-wal", "inkblot.db-shm",
               "inkblot.db-journal", "SyncState.json", "InkblotBlobs", "Assets", "Videos"]
      .map { root.appending(path: $0) }.filter { fm.fileExists(atPath: $0.path) }
    if !old.isEmpty {
      let alert = NSAlert()
      alert.alertStyle = .warning
      alert.messageText = "새 보관함으로 시작할까요?"
      alert.informativeText = "이 Mac에 저장된 이전 메모와 첨부 파일이 영구 삭제됩니다. 서버 주소와 인증 설정은 유지됩니다. 필요한 파일이 있다면 종료 후 먼저 백업하세요."
      alert.addButton(withTitle: "종료")
      alert.addButton(withTitle: "이전 데이터 삭제").hasDestructiveAction = true
      guard alert.runModal() == .alertSecondButtonReturn else { return false }
      for url in old { try fm.removeItem(at: url) }
    }
    UserDefaults.standard.removeObject(forKey: "lastSyncSuccess")
    try Library().write(db)
    return true
  }
}
