import AppKit

extension Library {
  func merging(_ local: Library, since base: Library?) throws -> Library {
    try Library.fromCore(mergeLibrary(local: local.coreJSON(), remote: coreJSON(), base: base?.coreJSON()))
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

// UniFFI calls are blocking. Keep DNS, TLS, file I/O and JSON conversion off the main actor.
private func transport<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
  do { return try await Task.detached(priority: .utility, operation: work).value }
  catch Failure.Http(let status) {
    throw SyncClient.Failure(status == 401 ? "인증 실패 · 토큰을 확인하세요." : "HTTP \(status)")
  } catch Failure.Network {
    throw SyncClient.Failure("서버 연결 실패 · 주소와 네트워크를 확인하세요.")
  } catch { throw SyncClient.Failure("동기화 데이터 또는 파일 오류") }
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

  init(root: URL, endpoint: URL, token: String) throws {
    guard validServer(endpoint: endpoint.absoluteString, token: token)
    else { throw Failure("서버 주소 또는 토큰 오류") }
    self.root = root
    self.endpoint = endpoint
    self.token = token
  }

  private var database: String { root.appending(path: "inkblot.db").path }
  func load() throws -> State? {
    if FileManager.default.fileExists(atPath: database), let json = try loadSync(path: database) {
      let state = try JSONDecoder().decode(State.self, from: Data(json.utf8))
      guard state.endpoint == endpoint else { throw Failure("기존 보관함의 서버 주소를 확인하세요.") }
      _ = try state.library.checked()
      return state
    }
    guard FileManager.default.fileExists(atPath: stateFile.path) else { return nil }
    let state = try JSONDecoder().decode(State.self, from: Data(contentsOf: stateFile))
    guard state.endpoint == endpoint,
      FileManager.default.fileExists(atPath: root.appending(path: "Library.json").path)
    else { throw Failure("동기화 서버 또는 보관함 변경 확인 필요") }
    _ = try state.library.checked()
    return state
  }

  func remember(_ state: State) throws {
    let data = try JSONEncoder().encode(state)
    if FileManager.default.fileExists(atPath: database) {
      try saveSync(path: database, state: String(decoding: data, as: UTF8.self))
    } else { try data.write(to: stateFile, options: .atomic) }
  }

  func testConnection() async throws {
    try await transport { try probeServer(endpoint: self.endpoint.absoluteString, token: self.token) }
  }

  func pull(_ state: State?) async throws -> State? {
    try await transport {
      let result = try pullNotes(endpoint: self.endpoint.absoluteString, token: self.token,
        prior: state?.tag, base: state?.library.coreJSON())
      if result.status == 304 { return state }
      if result.status == 404 { return nil }
      return State(endpoint: self.endpoint, tag: result.etag, library: try Library.fromCore(result.data))
    }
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
      let upload = fm.fileExists(atPath: file.path)
      if upload {
        if existing.contains(path) { continue }
        let attrs = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard attrs.isRegularFile == true, attrs.isSymbolicLink != true else {
          throw Failure("미디어 파일 오류")
        }
      }
      let local = upload ? file : dir.appending(path: ".download-" + UUID().uuidString)
      defer { if !upload { try? fm.removeItem(at: local) } }
      try await transport {
        try transferMedia(endpoint: self.endpoint.absoluteString, token: self.token, resource: path,
          path: local.path, upload: upload)
      }
      if !upload { try fm.moveItem(at: local, to: file) }
    }
  }

  func push(_ db: Library, over remote: State?) async throws -> State {
    let tag = try await transport {
      try pushNotes(endpoint: self.endpoint.absoluteString, token: self.token,
        library: db.coreJSON(), prior: remote?.tag, base: remote?.library.coreJSON())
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
