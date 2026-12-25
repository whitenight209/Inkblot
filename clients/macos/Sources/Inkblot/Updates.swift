import AppKit
import CryptoKit

struct ReleaseInfo: Decodable {
  struct Asset: Decodable {
    let id: Int
    let name: String
    let size: Int
  }
  let tag_name: String
  let draft: Bool
  let prerelease: Bool
  let assets: [Asset]
  var version: String { String(tag_name.dropFirst()) }
  var filename: String { "Inkblot-\(version)-macOS-arm64.zip" }

  static func parts(_ value: String) throws -> [Int] {
    let pieces = value.components(separatedBy: ".")
    let numbers = pieces.compactMap { Int($0) }
    guard numbers.count == 3, numbers.allSatisfy({ $0 >= 0 }),
      numbers.map(String.init).joined(separator: ".") == value
    else { throw UpdateError.invalid }
    return numbers
  }
  func newer(than current: String) throws -> Bool {
    guard !draft, !prerelease, tag_name.first == "v" else { throw UpdateError.invalid }
    return try Self.parts(current).lexicographicallyPrecedes(Self.parts(version))
  }
  func asset(_ suffix: String) throws -> Asset {
    let matches = assets.filter { $0.name == filename + suffix }
    guard matches.count == 1, let item = matches.first, item.id > 0,
      suffix.isEmpty ? (1...100_000_000).contains(item.size) : item.size == 64
    else { throw UpdateError.invalid }
    return item
  }
}

enum UpdateError: String, LocalizedError {
  case access = "GitHub에 연결할 수 없습니다. 인터넷 연결을 확인한 뒤 다시 시도하세요."
  case invalid = "업데이트 파일이나 서명을 확인할 수 없습니다. 기존 앱을 유지합니다."
  case location = "앱 위치에 쓸 수 없거나 다른 Inkblot 창이 실행 중입니다. 한 사본만 실행하고 다시 시도하세요."
  var errorDescription: String? { rawValue }
}

enum UpdateFeed {
  static let page = URL(string: "https://github.com/whitenight209/Inkblot/releases/latest")!
  static let publicKey = Data(base64Encoded: "vaCa+c0MhSO9GBkyVHI1zxbBmPhoFDH9ZoYCotWtRps=")!
  static func run(_ tool: String, _ arguments: [String], limit: Int = 1024 * 1024) throws -> Data {
    let p = Process()
    let pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = arguments
    p.standardInput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    p.standardOutput = pipe
    try p.run()
    var data = Data()
    while let chunk = try pipe.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
      guard data.count + chunk.count <= limit else {
        try pipe.fileHandleForReading.close()
        throw UpdateError.invalid
      }
      data.append(chunk)
    }
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { throw UpdateError.access }
    return data
  }
  static func fetch(_ url: URL, limit: Int) async throws -> Data {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    configuration.urlCache = nil
    configuration.timeoutIntervalForRequest = 20
    configuration.timeoutIntervalForResource = 120
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    let (bytes, response) = try await session.bytes(from: url)
    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
      http.url?.scheme == "https", response.expectedContentLength <= limit
    else { throw UpdateError.access }
    var data = Data()
    for try await byte in bytes {
      guard data.count < limit else { throw UpdateError.invalid }
      data.append(byte)
    }
    return data
  }
  static func latest(current: String) async throws -> ReleaseInfo? {
    let endpoint = URL(
      string: "https://api.github.com/repos/whitenight209/Inkblot/releases/latest")!
    let info = try JSONDecoder().decode(
      ReleaseInfo.self, from: await fetch(endpoint, limit: 1024 * 1024))
    return try info.newer(than: current) ? info : nil
  }
  static func prepare(_ info: ReleaseInfo) async throws -> SignedUpdate {
    let root = page.deletingLastPathComponent().appendingPathComponent("download")
      .appendingPathComponent(info.tag_name)
    func download(_ suffix: String) async throws -> Data {
      let item = try info.asset(suffix)
      let data = try await fetch(root.appendingPathComponent(item.name), limit: item.size)
      guard data.count == item.size else { throw UpdateError.invalid }
      return data
    }
    let signature = try await download(".sig")
    let zip = try await download("")
    try authenticate(zip, signature, publicKey)
    return SignedUpdate(zip: zip, version: info.version)
  }
  static func authenticate(_ zip: Data, _ signature: Data, _ key: Data) throws {
    let verifier = try Curve25519.Signing.PublicKey(rawRepresentation: key)
    guard verifier.isValidSignature(signature, for: zip) else { throw UpdateError.invalid }
  }
  static func unpack(_ bytes: Data, version: String, app: URL) throws -> StagedUpdate {
    let fm = FileManager.default
    guard app.pathExtension == "app",
      fm.isWritableFile(atPath: app.deletingLastPathComponent().path),
      app.standardizedFileURL.path == app.resolvingSymlinksInPath().path
    else { throw UpdateError.location }
    let dir = try fm.url(
      for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
    do {
      let zip = dir.appendingPathComponent("update.zip")
      try bytes.write(to: zip)
      _ = try run("/usr/bin/ditto", ["-x", "-k", zip.path, dir.path])
      let renamed = dir.appendingPathComponent("Thoth.app")
      let next = fm.fileExists(atPath: renamed.path) ? renamed : dir.appendingPathComponent("Inkblot.app")
      let plist = try Data(contentsOf: next.appendingPathComponent("Contents/Info.plist"))
      let fields =
        try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
      guard fields?["CFBundleIdentifier"] as? String == "local.inkblot.native",
        fields?["CFBundleShortVersionString"] as? String == version,
        fields?["CFBundleExecutable"] as? String == "Inkblot",
        fm.isExecutableFile(atPath: next.appendingPathComponent("Contents/MacOS/Inkblot").path)
      else { throw UpdateError.invalid }
      do { _ = try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", next.path]) } catch {
        throw UpdateError.invalid
      }
      try fm.removeItem(at: zip)
      return StagedUpdate(folder: dir, app: app, candidate: next)
    } catch {
      try? fm.removeItem(at: dir)
      throw error
    }
  }
}

struct SignedUpdate { let zip: Data, version: String }

struct StagedUpdate {
  let folder: URL, app: URL, candidate: URL
  func swap() throws {
    guard renamex_np(app.path, candidate.path, UInt32(RENAME_SWAP)) == 0 else {
      throw UpdateError.location
    }
  }
  func cleanup() { try? FileManager.default.removeItem(at: folder) }
}

@MainActor final class Updates: ObservableObject {
  static let shared = Updates()
  @Published var busy = false
  @Published var status = "업데이트 확인…"
  @Published var automatic = (UserDefaults.standard.object(forKey: "installSignedUpdates") as? Bool) ?? true {
    didSet {
      UserDefaults.standard.set(automatic, forKey: "installSignedUpdates")
      if !automatic {
        staged = nil
        status = "업데이트 확인…"
      } else {
        check(manual: false)
      }
    }
  }
  private var staged: SignedUpdate?
  private var restart = false
  private var timer: Timer?
  private var current: String? {
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
  }
  func start() {
    guard Session.demo == nil, current != nil, timer == nil else { return }
    check(manual: false)
    timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in
      Task { @MainActor in Updates.shared.check(manual: false) }
    }
  }
  func ask(_ message: String, _ detail: String, _ action: String? = nil) -> Bool {
    let alert = NSAlert()
    alert.messageText = message
    alert.informativeText = detail
    alert.addButton(withTitle: action ?? "확인")
    if action != nil { alert.addButton(withTitle: "나중에") }
    return alert.runModal() == .alertFirstButtonReturn
  }
  func check(manual: Bool) {
    guard Session.demo == nil, !busy, let current else { return }
    if staged != nil {
      if manual && ask("업데이트가 준비되었습니다.", "저장 후 앱을 다시 엽니다.", "지금 재시작") { quit() }
      return
    }
    busy = true
    Task {
      defer { busy = false }
      do {
        guard
          let info = try await Task.detached(
            priority: .utility, operation: { try await UpdateFeed.latest(current: current) }
          ).value
        else {
          status = "업데이트 확인…"
          if manual { _ = ask("최신 버전입니다.", "Inkblot " + current) }
          return
        }
        status = "Inkblot \(info.version) 업데이트…"
        if manual {
          guard ask(status, "GitHub 릴리즈에서 서명된 앱을 받아 저장 후 재시작합니다.", "다운로드 및 재시작") else { return }
        } else if !automatic {
          return
        }
        let ready = try await Task.detached(
          priority: .utility, operation: { try await UpdateFeed.prepare(info) }
        ).value
        guard manual || automatic else {
          return
        }
        staged = ready
        status = "종료 시 업데이트 · 지금 재시작…"
        if manual { quit() }
      } catch {
        status = "업데이트 다시 확인…"
        if manual && ask("업데이트를 완료하지 못했습니다.", error.localizedDescription, "GitHub에서 보기") {
          NSWorkspace.shared.open(UpdateFeed.page)
        }
      }
    }
  }
  func quit() {
    guard NSApp.modalWindow == nil, !NSApp.windows.contains(where: { $0.attachedSheet != nil })
    else {
      _ = ask("열려 있는 시트를 먼저 닫으세요.", "업데이트는 다음 정상 종료 시 적용됩니다.")
      return
    }
    restart = true
    NSApp.terminate(nil)
    restart = false
  }
  func finish() {
    guard let staged else { return }
    do {
      let app = Bundle.main.bundleURL
      let others = NSRunningApplication.runningApplications(
        withBundleIdentifier: "local.inkblot.native")
      guard
        !others.contains(where: {
          $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
            && $0.bundleURL?.resolvingSymlinksInPath().path == app.resolvingSymlinksInPath().path
        })
      else { throw UpdateError.location }
      let installed = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
      guard
        let fields = try PropertyListSerialization.propertyList(from: installed, format: nil)
          as? [String: Any],
        fields["CFBundleIdentifier"] as? String == "local.inkblot.native",
        fields["CFBundleShortVersionString"] as? String == current
      else { throw UpdateError.location }
      let staged = try UpdateFeed.unpack(staged.zip, version: staged.version, app: app)
      defer { staged.cleanup() }
      try staged.swap()
      if restart {
        let launch = Process()
        launch.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        launch.arguments = ["-n", staged.app.path]
        do { try launch.run() } catch {
          try staged.swap()
          throw error
        }
      }
    } catch { _ = ask("업데이트를 적용하지 못했습니다.", error.localizedDescription) }
  }
}
