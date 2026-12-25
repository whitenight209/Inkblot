import AppKit

extension Library {
  // The first folder is local to each new installation. Adopt the server's ID.
  func merging(_ local: Library, since base: Library?) throws -> Library {
    if base == self && local.folders.first?.id == folders.first?.id { return try local.checked() }
    var local = local
    let home = folders[0].id
    let old = local.folders[0].id
    if old != home {
      guard base == nil, !local.folders.contains(where: { $0.id == home }) else {
        throw CocoaError(.fileReadCorruptFile)
      }
      local.folders[0] = folders[0]
      for i in local.notes.indices where local.notes[i].folder == old {
        local.notes[i].folder = home
      }
      for i in local.folders.indices where local.folders[i].parent == old {
        local.folders[i].parent = home
      }
    }

    func combine<T: Identifiable & Equatable>(
      _ remote: [T], _ mine: [T], _ previous: [T], conflict: (T) -> T?
    ) -> [T] where T.ID == UUID {
      let before = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
      let here = Dictionary(uniqueKeysWithValues: mine.map { ($0.id, $0) })
      let there = Set(remote.map(\.id))
      var result = [T]()
      for item in remote {
        let prior = before[item.id]
        let edit = here[item.id]
        if item == prior {
          if let edit { result.append(edit) }
        } else {
          result.append(item)
          if let edit, edit != prior, edit != item, let copy = conflict(edit) {
            result.append(copy)
          }
        }
      }
      // A permanent deletion wins over an unchanged record. Keep concurrent edits.
      return result + mine.filter { !there.contains($0.id) && $0 != before[$0.id] }
    }

    var merged = self
    merged.folders = combine(folders, local.folders, base?.folders ?? []) { _ in nil }
    merged.smart = combine(smart, local.smart, base?.smart ?? []) {
      var copy = $0
      copy.id = UUID()
      copy.name += " (충돌 사본)"
      return copy
    }
    merged.notes = combine(notes, local.notes, base?.notes ?? []) {
      var copy = $0
      copy.id = UUID()
      copy.body = "충돌 사본\n" + copy.body
      return copy
    }
    let ids = Set(merged.folders.map(\.id))
    for i in merged.notes.indices where !ids.contains(merged.notes[i].folder) {
      merged.notes[i].folder = home
    }
    for i in merged.folders.indices {
      let f = merged.folders[i]
      if let p = f.parent,
        !ids.contains(p) || merged.ancestors(p).contains(where: { $0.id == f.id })
      {
        merged.folders[i].parent = nil
      }
    }
    return try merged.checked()
  }

  var mediaPaths: Set<String> {
    var paths = Set<String>()
    for note in notes {
      for line in note.body.split(whereSeparator: \.isNewline) {
        guard let card = Embed.parse(String(line)) else { continue }
        if card.kind == .video, let name = ClipStore.localName(card.address) {
          paths.insert("Videos/" + name)
        } else if [.image, .file].contains(card.kind), UUID(uuidString: card.address) != nil {
          paths.insert("Assets/" + card.address)
        }
      }
    }
    return paths
  }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
}

struct SyncClient {
  struct State: Codable {
    let endpoint: URL
    let tag: String
    let library: Library
  }
  struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }
  let root: URL
  let endpoint: URL
  let token: String
  private var stateFile: URL { root.appending(path: "SyncState.json") }
  private static let session = URLSession(
    configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)

  init(root: URL, endpoint: URL, token: String) throws {
    guard let host = endpoint.host, endpoint.user == nil, endpoint.password == nil,
      endpoint.query == nil, endpoint.fragment == nil,
      endpoint.scheme == "https"
        || (endpoint.scheme == "http" && ["127.0.0.1", "localhost"].contains(host)),
      token.utf8.count >= 32, token.utf8.allSatisfy({ (33...126).contains($0) })
    else { throw Failure("서버 주소 또는 토큰 오류") }
    self.root = root
    self.endpoint = endpoint
    self.token = token
  }

  func load() throws -> State? {
    guard FileManager.default.fileExists(atPath: stateFile.path) else { return nil }
    let state = try JSONDecoder().decode(State.self, from: Data(contentsOf: stateFile))
    guard state.endpoint == endpoint,
      FileManager.default.fileExists(atPath: root.appending(path: "Library.json").path)
    else { throw Failure("동기화 서버 또는 보관함 변경 확인 필요") }
    _ = try state.library.checked()
    return state
  }

  func remember(_ state: State) throws {
    try JSONEncoder().encode(state).write(to: stateFile, options: .atomic)
  }

  private func request(_ path: String, _ method: String = "GET") -> URLRequest {
    var req = URLRequest(url: endpoint.appending(path: "v1/" + path))
    req.httpMethod = method
    req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    return req
  }

  private func check(_ response: URLResponse, _ allowed: [Int]) throws -> HTTPURLResponse {
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    guard allowed.contains(http.statusCode) else { throw Failure("HTTP \(http.statusCode)") }
    return http
  }

  func testConnection() async throws {
    var req = request("library", "HEAD")
    req.timeoutInterval = 10
    let (_, response) = try await Self.session.data(for: req)
    let http = try check(response, [200, 401, 404])
    if http.statusCode == 401 { throw Failure("인증 실패 · 토큰을 확인하세요.") }
    if http.statusCode == 200 && http.value(forHTTPHeaderField: "ETag") != nil { return }
    if http.statusCode == 404 {
      // An empty server still requires authorization, unlike a missing route.
      req.setValue(nil, forHTTPHeaderField: "Authorization")
      let (_, probe) = try await Self.session.data(for: req)
      if (probe as? HTTPURLResponse)?.statusCode == 401 { return }
    }
    throw Failure("서버 주소를 확인하세요.")
  }

  func pull(_ state: State?) async throws -> State? {
    var req = request("library")
    req.setValue(state?.tag, forHTTPHeaderField: "If-None-Match")
    let (data, response) = try await Self.session.data(for: req)
    let http = try check(response, state == nil ? [200, 404] : [200, 304])
    if http.statusCode == 304 { return state }
    if http.statusCode == 404 { return nil }
    guard let tag = http.value(forHTTPHeaderField: "ETag") else {
      throw URLError(.badServerResponse)
    }
    let db = try JSONDecoder().decode(Library.self, from: data).checked()
    return State(endpoint: endpoint, tag: tag, library: db)
  }

  func transfer(_ db: Library, remote: Library?) async throws {
    let existing = remote?.mediaPaths ?? []
    let fm = FileManager.default
    for path in db.mediaPaths {
      let file = root.appending(path: path)
      let dir = file.deletingLastPathComponent()
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      guard
        dir.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path
          == root.resolvingSymlinksInPath().standardizedFileURL.path
      else { throw Failure("미디어 경로 오류") }
      if !fm.fileExists(atPath: file.path) {
        let (temp, response) = try await Self.session.download(for: request(path))
        _ = try check(response, [200])
        try fm.moveItem(at: temp, to: file)
      } else if !existing.contains(path) {
        let attrs = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink != true else {
          throw Failure("미디어 파일 오류")
        }
        let (_, head) = try await Self.session.data(for: request(path, "HEAD"))
        if try check(head, [200, 404]).statusCode == 404 {
          var req = request(path, "PUT")
          req.setValue("*", forHTTPHeaderField: "If-None-Match")
          let (_, response) = try await Self.session.upload(for: req, fromFile: file)
          _ = try check(response, [204, 412])
        }
      }
    }
  }

  func push(_ db: Library, over remote: State?) async throws -> State {
    var req = request("library", "PUT")
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue(
      remote?.tag ?? "*", forHTTPHeaderField: remote == nil ? "If-None-Match" : "If-Match")
    let (_, response) = try await Self.session.upload(for: req, from: JSONEncoder().encode(db))
    guard let tag = try check(response, [204]).value(forHTTPHeaderField: "ETag") else {
      throw URLError(.badServerResponse)
    }
    return State(endpoint: endpoint, tag: tag, library: db)
  }
}

extension Workspace {
  var syncRoot: URL { store.url.deletingLastPathComponent() }

  func startSync() {
    do {
      if let config = try SyncConfig.read(syncRoot) {
        syncStatus.config = config
        if config.active { try configure(config, save: false) }
      }
    } catch {
      reportSync("동기화 중지 · " + error.localizedDescription)
    }
    Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(15)) } catch { return }
        guard let self else { return }
        self.syncNow()
      }
    }
  }

  func configure(_ config: SyncConfig, save: Bool) throws {
    guard !syncStatus.busy else { throw SyncClient.Failure("동기화 중입니다.") }
    let client = try config.client(syncRoot)
    let state = config.active ? try client.load() : nil
    if !config.active && config.endpoint != syncStatus.config?.endpoint { _ = try client.load() }
    if save {
      try config.write(syncRoot)
      if config.endpoint != syncStatus.config?.endpoint { syncStatus.lastSuccess = nil }
    }
    syncStatus.config = config
    syncClient = config.active ? client : nil
    syncState = state
    syncedRevision = nil
    reportSync(config.active ? "연결 대기" : "이 Mac에 저장")
    syncNow()
  }

  private func reportSync(_ message: String) {
    syncStatus.message = message
    window.subtitle = message
  }

  func syncNow() {
    guard let client = syncClient, !syncStatus.busy else { return }
    syncStatus.busy = true
    reportSync("동기화 중…")
    Task {
      defer { syncStatus.busy = false }
      do {
        let remote = try await client.pull(syncState)
        if syncedRevision != store.revision || remote?.tag != syncState?.tag {
          syncedRevision = nil
          guard !store.dirty, window.attachedSheet == nil, NSApp.modalWindow == nil else {
            reportSync("동기화 대기 중")
            return
          }
          let revision = store.revision
          let local = store.db
          let merged = try remote?.library.merging(local, since: syncState?.library) ?? local
          try await client.transfer(merged, remote: remote?.library)
          // Never replace edits made while a download was in flight.
          if store.revision == revision && window.attachedSheet == nil
            && NSApp.modalWindow == nil
          {
            if merged != local || !FileManager.default.fileExists(atPath: store.url.path) {
              store.db = merged
              store.save()
              if store.dirty { throw SyncClient.Failure("로컬 저장 실패") }
              if case .folder(let id) = scope, !merged.folders.contains(where: { $0.id == id })
              {
                scope = .all
              }
              if case .smart(let id) = scope, !merged.smart.contains(where: { $0.id == id }) {
                scope = .all
              }
            }
            let saved = store.revision
            if let remote, remote.tag != syncState?.tag {
              try client.remember(remote)
              syncState = remote
            }
            if merged != remote?.library {
              let sent = try await client.push(merged, over: remote)
              try client.remember(sent)
              syncState = sent
            }
            syncedRevision = saved
          }
        }
        if syncedRevision == store.revision && !store.dirty {
          syncStatus.lastSuccess = Date()
          reportSync("동기화됨")
        } else {
          reportSync("동기화 대기 중")
        }
      } catch {
        reportSync("동기화 재시도 · " + error.localizedDescription)
      }
    }
  }
}
