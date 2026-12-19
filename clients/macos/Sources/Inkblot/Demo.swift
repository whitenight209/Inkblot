import SwiftUI

enum Session {
  static let demo: URL? = {
    guard let i = CommandLine.arguments.firstIndex(of: "--demo") else { return nil }
    guard CommandLine.arguments.indices.contains(i + 1) else { fatalError("Missing demo path") }
    let base = URL(filePath: CommandLine.arguments[i + 1], directoryHint: .isDirectory)
      .resolvingSymlinksInPath()
    guard base.lastPathComponent.hasPrefix("InkblotDemo."),
      FileManager.default.fileExists(atPath: base.appending(path: ".demo").path)
    else { fatalError("Invalid demo path") }
    return base
  }()
  static let preferences: UserDefaults = {
    if let demo {
      let defaults = UserDefaults(suiteName: "local.inkblot." + demo.lastPathComponent)!
      return defaults
    }
    return .standard
  }()
  @MainActor static func seed(_ store: Store) {
    guard demo != nil, store.loaded, !FileManager.default.fileExists(atPath: store.url.path) else {
      return
    }
    #if DEBUG
      if CommandLine.arguments.contains("--regression"),
        CommandLine.arguments.contains("--folders-only"),
        let demo, FileManager.default.fileExists(atPath: demo.appending(path: ".regression").path)
      {
        store.db = Workspace.folderFixture()
        store.save()
        return
      }
    #endif
    var db = Library()
    let work = Folder(name: "프로젝트")
    let travel = Folder(name: "여행")
    db.folders += [work, travel]
    db.smart = [Smart(name: "할 일", query: "[ ]")]
    db.notes = [
      Note(
        folder: work.id,
        body: """
          주말 기록
          산책하며 발견한 **작은 서점**과 카페

          ## 이번 주 할 일
          - [x] 지도에 위치 저장
          - [ ] 읽고 싶은 책 고르기
          - [ ] 다음 모임 일정 잡기

          > 오른쪽 동그라미를 눌러 보세요.

          | 장소 | 시간 |
          | --- | --- |
          | 서점 | 11:00 |
          | 카페 | 13:00 |

          #산책 #독서
          """, pinned: true),
      Note(
        folder: db.folders[0].id,
        body:
          "Markdown 사용법\n⌘⇧P로 보기 전환\n\n**굵게** · *기울임* · ==강조==\n\n```swift\nlet pen = 1\n```\n#독서"),
      Note(folder: travel.id, body: "강릉 여행\n바다를 따라 걷는 길\n- [ ] 기차 예약\n#산책"),
      Note(folder: work.id, body: "디자인 회의\n목요일 오후 3시", updated: Date().addingTimeInterval(-86400)),
      Note(
        folder: db.folders[0].id, body: "장보기\n우유와 사과",
        updated: Date().addingTimeInterval(-3 * 86400)),
      Note(folder: travel.id, body: "복구 연습\n이 메모를 복구해 보세요.", deleted: Date()),
    ]
    store.db = db
    store.save()
  }
}

extension Session {
  // A demo can optionally compare its freshly loaded model to a pre-restart snapshot.
  @MainActor static func verifyReload(_ store: Store) {
    guard let demo, store.loaded else { return }
    let snapshot = demo.appending(path: ".before-restart.json")
    guard FileManager.default.fileExists(atPath: snapshot.path),
      let previous = try? Library.read(snapshot)
    else { return }
    let same =
      previous.notes == store.db.notes && previous.folders == store.db.folders
      && previous.smart == store.db.smart
    let additions =
      InsertKind.allCases.filter(\.extra).map { String(describing: $0) } + ["turn", "duplicate"]
    let available = additions.filter { name in
      guard let first = EditorCommand.matching(name).first else { return false }
      return first.search.split(separator: " ").first.map(String.init) == name
    }
    let report =
      "pid=\(ProcessInfo.processInfo.processIdentifier) equal=\(same) notes=\(store.db.notes.count) pinned=\(store.db.notes.filter { $0.pinned }.count) published=\(store.db.notes.filter { $0.status == .published }.count) commands=\(EditorCommand.all.count) slash=\(available.joined(separator: ","))"
    try? Data(report.utf8).write(to: demo.appending(path: ".reload-result"), options: .atomic)
  }
}
