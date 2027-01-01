import Foundation
import Testing

@testable import Inkblot

@Suite(.serialized)
@MainActor
struct FolderLockTests {
  private let secret = "여행 🔐 café"
  // Reuse the persisted setup in the visibility matrix. Each case loads a fresh session.
  private static let parent = Folder(name: "개인")
  private static let initial: [String: Any] = {
    let name = "local.inkblot.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    let session = FolderLocks(defaults)
    precondition(session.lock(parent.id, password: "matrix"))
    return defaults.persistentDomain(forName: name)!
  }()

  private func fixture(seed: Bool = false, _ run: (Store, FolderLocks, UserDefaults) -> Void) {
    let name = "local.inkblot.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    if seed { defaults.setPersistentDomain(Self.initial, forName: name) }
    let url = URL.temporaryDirectory.appending(path: name + ".json")
    let store = Store(url: url)
    run(store, FolderLocks(defaults), defaults)
  }

  enum Location: CaseIterable {
    case root, protected, child, grandchild, sibling
  }
  struct Scenario: CustomStringConvertible {
    let location: Location
    let published, trash, pinned, alphabetical, indexed: Bool
    var description: String {
      "\(location) \(published ? "published" : "draft") \(trash ? "trash" : "live") \(pinned ? "pin" : "normal") \(alphabetical ? "title" : "date") \(indexed ? "indexed" : "scan")"
    }
    static let cases = Location.allCases.flatMap { location in
      (0..<32).map { mask in
        Scenario(
          location: location, published: mask & 1 != 0, trash: mask & 2 != 0,
          pinned: mask & 4 != 0, alphabetical: mask & 8 != 0, indexed: mask & 16 != 0)
      }
    }
  }

  @Test(arguments: Scenario.cases)
  func visibility(_ test: Scenario) {
    fixture(seed: true) { store, locks, _ in
      let parent = Self.parent
      let child = Folder(name: "기록", parent: parent.id)
      let deep = Folder(name: "일지", parent: child.id)
      let sibling = Folder(name: "개인 자료")
      let root = store.db.folders[0]
      let folder: Folder
      switch test.location {
      case .root: folder = root
      case .protected: folder = parent
      case .child: folder = child
      case .grandchild: folder = deep
      case .sibling: folder = sibling
      }
      let note = Note(
        folder: folder.id, body: "일기장\n#숨은태그",
        attachments: [Attachment(name: "보고서", data: Data(), recognized: "인식문자")],
        pinned: test.pinned, deleted: test.trash ? Date() : nil,
        publication: test.published ? .published : .draft)
      let smart = Smart(name: "검색", query: "보고서")
      let control = Note(folder: root.id, body: "공개")
      store.db.folders += [deep, sibling, child, parent]
      store.db.notes = [note, control]
      store.db.smart = [smart]
      let original = store.db
      let visible = test.location == .root || test.location == .sibling
      let live = visible && !test.trash
      #expect(locks.contains(parent.id))
      let display = locks.display(store)
      let list = locks.listings(store)
      #expect(display.notes.contains(note) == visible)
      #expect(display.notes.contains(control))
      #expect(display.folders.contains(parent))
      #expect(!display.folders.contains(child) && !display.folders.contains(deep))
      #expect(list.tags.contains("숨은태그") == live)
      #expect(list.count(.smart(smart.id)) == (live ? 1 : 0))
      #expect(list.count(.tag("숨은태그")) == (live ? 1 : 0))
      #expect(list.count(.trash) == (test.trash && visible ? 1 : 0))
      let scope: Scope = test.trash ? .trash : .all
      let results = list.results(scope, query: "", alphabetical: test.alphabetical)
      #expect(results.contains(note) == visible)
      #expect(list.matching([note.id], trash: test.trash).contains(note) == visible)
      for term in ["일기장", "숨은태그", "보고서", "인식문자"] {
        let request = SearchRequest(
          query: term, trash: test.trash,
          alphabetical: test.alphabetical, revision: store.revision)
        let hits = request.matches(display.notes, indexed: test.indexed ? [note.id] : [])
        #expect(hits.contains(note.id) == visible)
      }
      #expect(InsertChoice.notes("일기장", in: display, excluding: nil).isEmpty == !live)
      #expect(store.db == original)
    }
  }

  @Test func passwordLifecycle() {
    fixture { store, locks, defaults in
      let first = store.db.folders[0].id
      let second = Folder(name: "두 번째")
      store.db.folders.append(second)
      for invalid in ["", "\n", "\t  ", "\u{3000}"] {
        #expect(!locks.lock(first, password: invalid))
        #expect(!locks.configured)
      }
      #expect(locks.lock(first, password: secret))
      #expect(locks.lock(second.id))
      #expect(locks.accepts(secret.decomposedStringWithCanonicalMapping))
      for invalid in ["", secret + " ", secret.uppercased(), "다른 암호"] {
        #expect(!locks.enter(first, in: store.db, password: invalid))
        #expect(locks.opened.isEmpty)
      }
      #expect(locks.enter(first, in: store.db, password: secret))
      #expect(!locks.enter(second.id, in: store.db, password: "no"))
      #expect(locks.opened == [first])
      #expect(locks.enter(second.id, in: store.db, password: secret))
      #expect(locks.opened == [second.id])
      let reopened = FolderLocks(defaults)
      #expect(reopened.opened.isEmpty)
      #expect(reopened.contains(first) && reopened.contains(second.id))
      #expect(!reopened.remove(first, password: "wrong"))
      #expect(reopened.remove(first, password: secret))
      #expect(reopened.accepts(secret) && reopened.contains(second.id))
      #expect(reopened.remove(second.id, password: secret))
      #expect(!FolderLocks(defaults).configured)
    }
  }

  @Test func changeSharedPassword() {
    fixture { store, locks, defaults in
      let root = store.db.folders[0].id
      let sibling = Folder(name: "다른 폴더")
      store.db.folders.append(sibling)
      #expect(locks.lock(root, password: secret))
      #expect(locks.lock(sibling.id))
      #expect(locks.enter(root, in: store.db, password: secret))
      #expect(!locks.changePassword(from: "wrong", to: "changed"))
      #expect(!locks.changePassword(from: secret, to: "  "))
      #expect(locks.opened == [root])
      #expect(locks.changePassword(from: secret, to: "changed"))
      #expect(locks.opened.isEmpty)
      let reloaded = FolderLocks(defaults)
      #expect(!reloaded.accepts(secret))
      #expect(reloaded.enter(root, in: store.db, password: "changed"))
      #expect(reloaded.enter(sibling.id, in: store.db, password: "changed"))
    }
  }

  @Test func nestedLocksAndNavigation() {
    fixture { store, locks, _ in
      let root = store.db.folders[0].id
      let child = Folder(name: "하위", parent: root)
      let deep = Folder(name: "하위 2", parent: child.id)
      store.db.folders += [child, deep]
      let note = Note(folder: deep.id, body: "secret")
      store.db.notes = [note]
      #expect(locks.lock(root, password: secret))
      #expect(locks.lock(child.id))
      #expect(locks.enter(root, in: store.db, password: secret))
      #expect(locks.closed(deep.id, in: store.db))
      #expect(locks.listings(store).count(.all) == 0)
      #expect(locks.enter(deep.id, in: store.db, password: secret))
      #expect(locks.listings(store).count(.all) == 1)
      locks.restrict(to: .folder(child.id), in: store.db)
      #expect(locks.opened == [root, child.id])
      locks.restrict(to: .folder(root), in: store.db)
      #expect(locks.opened == [root])
      #expect(locks.display(store).notes.isEmpty)
      for scope: Scope? in [.all, .trash, .tag("tag"), .smart(UUID()), nil] {
        #expect(locks.enter(deep.id, in: store.db, password: secret))
        locks.restrict(to: scope, in: store.db)
        #expect(locks.opened.isEmpty)
        #expect(locks.listings(store).count(.all) == 0)
      }
      #expect(locks.remove(root, password: secret))
      #expect(locks.closed(deep.id, in: store.db))
    }
  }

  @Test func changesFromSync() {
    fixture { store, locks, _ in
      let parent = Folder(name: "보호")
      let child = Folder(name: "이동")
      store.db.folders += [parent, child]
      store.db.notes = [Note(folder: child.id, body: "#숨김")]
      #expect(locks.lock(parent.id, password: secret))
      #expect(locks.listings(store).count(.all) == 1)
      store.db.folders[1].name = "이름 변경"
      let movedIn = store.db.reparent(child.id, to: parent.id)
      #expect(movedIn)
      #expect(locks.listings(store).tags.isEmpty)
      #expect(locks.display(store).notes.isEmpty)
      store.db.notes.append(Note(folder: parent.id, body: "새 문서"))
      #expect(locks.listings(store).count(.all) == 0)
      let movedOut = store.db.reparent(child.id, to: nil)
      #expect(movedOut)
      #expect(locks.display(store).notes.count == 1)
      #expect(locks.listings(store).tags == ["숨김"])
    }
  }
}
