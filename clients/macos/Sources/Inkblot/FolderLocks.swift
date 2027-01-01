import AppKit
import CommonCrypto

// Presentation policy for this Mac. Never write the masked projection to Store.
@MainActor final class FolderLocks {
  private struct State: Codable {
    let salt: [UInt8]
    let verifier: [UInt8]
    var targets = Set<UUID>()
  }

  private let defaults: UserDefaults
  private static let key = "folderLocks.v1"
  private var state: State?
  private(set) var revision: UInt64 = 0
  private(set) var opened = Set<UUID>()
  private var cached: (revision: UInt64, library: Library)?
  private let index = NoteListIndex()

  init(_ defaults: UserDefaults) {
    self.defaults = defaults
    if let data = defaults.data(forKey: Self.key) {
      state = try? JSONDecoder().decode(State.self, from: data)
    }
  }

  var configured: Bool { state != nil }
  func contains(_ target: UUID) -> Bool { state?.targets.contains(target) == true }

  private static func derive(_ password: String, salt: [UInt8]) -> [UInt8]? {
    let bytes = Array(password.precomposedStringWithCanonicalMapping.utf8CString)
    var hash = [UInt8](repeating: 0, count: 32)
    let result = CCKeyDerivationPBKDF(
      CCPBKDFAlgorithm(kCCPBKDF2), bytes, bytes.count - 1, salt, salt.count,
      CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &hash, 32)
    return result == kCCSuccess ? hash : nil
  }

  func accepts(_ password: String) -> Bool {
    guard let state, state.verifier.count == 32, let hash = Self.derive(password, salt: state.salt)
    else { return false }
    return timingsafe_bcmp(hash, state.verifier, hash.count) == 0
  }

  private func setPassword(_ password: String) -> Bool {
    guard !password.allSatisfy(\.isWhitespace) else { return false }
    let salt = (0..<16).map { _ in UInt8.random(in: .min ... .max) }
    guard let hash = Self.derive(password, salt: salt) else { return false }
    state = State(salt: salt, verifier: hash, targets: state?.targets ?? [])
    return true
  }

  func changePassword(from old: String, to new: String) -> Bool {
    guard accepts(old), setPassword(new) else { return false }
    opened = []
    save()
    return true
  }

  @discardableResult
  func lock(_ target: UUID, password: String? = nil) -> Bool {
    if state == nil {
      guard let password, setPassword(password) else { return false }
    }
    state?.targets.insert(target)
    save()
    return true
  }

  @discardableResult
  func remove(_ target: UUID, password: String) -> Bool {
    guard contains(target), accepts(password) else { return false }
    opened.remove(target)
    state?.targets.remove(target)
    if state?.targets.isEmpty == true { state = nil }
    save()
    return true
  }

  private func save() {
    if let state {
      defaults.set(try! JSONEncoder().encode(state), forKey: Self.key)
    } else {
      defaults.removeObject(forKey: Self.key)
    }
    invalidate()
  }

  private func invalidate() {
    revision &+= 1
    cached = nil
    index.invalidate()
  }

  func path(_ id: UUID, in db: Library) -> Set<UUID> {
    guard let state else { return [] }
    let ids = db.ancestors(id).map(\.id) + [id]
    return state.targets.intersection(ids)
  }

  func closed(_ id: UUID, in db: Library) -> Bool {
    !path(id, in: db).isSubset(of: opened)
  }

  func enter(_ id: UUID, in db: Library, password: String) -> Bool {
    let required = path(id, in: db)
    guard !required.isEmpty, accepts(password) else { return false }
    opened = required
    invalidate()
    return true
  }

  func restrict(to scope: Scope?, in db: Library) {
    guard !opened.isEmpty else { return }
    let keep: Set<UUID>
    if case .folder(let id) = scope { keep = path(id, in: db) } else { keep = [] }
    guard !opened.isSubset(of: keep) else { return }
    opened.formIntersection(keep)
    invalidate()
  }

  func display(_ store: Store) -> Library {
    guard configured else { return store.db }
    if let cached, cached.revision == store.revision { return cached.library }
    var result = store.db
    var hidden = Set<UUID>()
    for folder in result.descendantsList() {
      if (contains(folder.id) && !opened.contains(folder.id))
        || folder.parent.map(hidden.contains) == true
      {
        hidden.insert(folder.id)
      }
    }
    result.notes.removeAll { hidden.contains($0.folder) }
    result.folders.removeAll { $0.parent.map(hidden.contains) == true }
    for i in result.folders.indices where hidden.contains(result.folders[i].id) {
      result.folders[i].defaultTags = nil
    }
    cached = (store.revision, result)
    index.invalidate()
    return result
  }

  func listings(_ store: Store) -> NoteListIndex {
    guard configured else { return store.listings }
    index.refresh(display(store))
    return index
  }
}

extension Workspace {
  var visibleLibrary: Library { locks.display(store) }
  var listings: NoteListIndex { locks.listings(store) }
  func closed(_ id: UUID) -> Bool { locks.closed(id, in: db) }
  var destinations: [Folder] { visibleLibrary.descendantsList().filter { !closed($0.id) } }

  private func prompt(
    _ title: String, _ detail: String, button: String, setup: Bool = false,
    verify: (String) -> Bool
  ) -> Bool {
    guard window.attachedSheet == nil, NSApp.modalWindow == nil else { return false }
    let alert = NSAlert()
    alert.icon = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "폴더 잠금")
    alert.messageText = title
    alert.informativeText = detail
    alert.addButton(withTitle: button)
    alert.addButton(withTitle: "취소").keyEquivalent = "\u{1b}"
    let box = NSView(frame: NSRect(x: 0, y: 0, width: 288, height: setup ? 70 : 34))
    func field(_ label: String, _ y: CGFloat) -> NSSecureTextField {
      let field = NSSecureTextField(frame: NSRect(x: 0, y: y, width: 288, height: 28))
      field.placeholderString = label
      field.setAccessibilityLabel(label)
      field.bezelStyle = .roundedBezel
      field.font = .systemFont(ofSize: 14)
      box.addSubview(field)
      return field
    }
    let password = field(setup ? "새 비밀번호" : "공용 비밀번호", setup ? 39 : 3)
    let repeatField = setup ? field("비밀번호 확인", 3) : nil
    password.nextKeyView = repeatField ?? alert.buttons[0]
    repeatField?.nextKeyView = alert.buttons[0]
    alert.accessoryView = box
    alert.layout()
    alert.window.initialFirstResponder = password
    while true {
      alert.window.makeFirstResponder(password)
      guard alert.runModal() == .alertFirstButtonReturn else { return false }
      let value = password.stringValue
      password.stringValue = ""
      let matches = repeatField == nil || value == repeatField?.stringValue
      repeatField?.stringValue = ""
      if value.allSatisfy(\.isWhitespace) {
        alert.informativeText = "비밀번호를 입력하세요."
      } else if !matches {
        alert.informativeText = "입력한 비밀번호가 일치하지 않습니다."
      } else if verify(value) {
        return true
      } else {
        alert.informativeText = "비밀번호가 올바르지 않습니다. 다시 입력하세요."
      }
      alert.layout()
    }
  }

  func lockFolder(_ folder: Folder) {
    guard !closed(folder.id), db.folders.contains(folder) else { return }
    if locks.configured {
      guard locks.lock(folder.id) else { return }
    } else {
      guard
        prompt(
          "폴더 공용 비밀번호 설정",
          "이 Mac에서 잠긴 폴더와 하위 폴더를 열 때 사용합니다. 메모 파일과 서버 데이터는 암호화되지 않습니다.",
          button: "잠그기", setup: true, verify: { locks.lock(folder.id, password: $0) })
      else { return }
    }
    if case .folder(let id) = scope, closed(id) { scope = .all }
    query = ""
    batch = []
    refresh()
  }

  func removeLock(_ folder: Folder) {
    guard
      prompt(
        "‘\(folder.name)’ 잠금 해제", "이 폴더의 비밀번호 보호를 해제합니다.",
        button: "잠금 해제", verify: { locks.remove(folder.id, password: $0) })
    else { return }
    refresh()
  }

  func changeFolderPassword() {
    var old = ""
    guard
      prompt(
        "공용 비밀번호 변경", "현재 폴더 공용 비밀번호를 입력하세요.", button: "계속",
        verify: { value in
          guard locks.accepts(value) else { return false }
          old = value
          return true
        })
    else { return }
    guard
      prompt(
        "새 공용 비밀번호 설정", "이 Mac의 모든 잠긴 폴더에 적용됩니다.", button: "변경",
        setup: true, verify: { locks.changePassword(from: old, to: $0) })
    else { return }
    if case .folder(let id) = scope, closed(id) { scope = .all }
    refresh()
  }

  func closeFolders() {
    guard !locks.opened.isEmpty else { return }
    // Closing an active sketch or embed form would discard unsaved input.
    if shell.detail.panel != nil && (controller.embedRequest != nil || (media != nil && editable)) {
      shell.detail.relockAfterPanel = true
      return
    }
    if controller.view?.hasMarkedText() == true { controller.view?.unmarkText() }
    locks.restrict(to: .all, in: db)
    media = nil
    exporting = nil
    controller.embedRequest = nil
    scope = .all
    query = ""
    batch = []
    refresh()
  }

  func enterFolder(_ id: UUID) -> Bool {
    guard let folder = db.folders.first(where: { $0.id == id }) else { return false }
    guard closed(id) else { return true }
    return prompt(
      "‘\(folder.name)’ 열기", "폴더 공용 비밀번호를 입력하세요.", button: "열기",
      verify: { locks.enter(id, in: db, password: $0) })
  }
}
