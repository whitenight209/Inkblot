import SwiftUI

struct SyncConfig: Codable {
  let endpoint: URL
  let token: String
  let enabled: Bool?
  var active: Bool { enabled ?? true }

  func client(_ root: URL) throws -> SyncClient {
    try SyncClient(root: root, endpoint: endpoint, token: token)
  }

  static func read(_ root: URL) throws -> Self? {
    let file = root.appending(path: "Sync.json")
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
  }

  func write(_ root: URL) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let temp = root.appending(path: UUID().uuidString)
    defer { try? fm.removeItem(at: temp) }
    guard fm.createFile(atPath: temp.path, contents: nil, attributes: [.posixPermissions: 0o600])
    else { throw SyncClient.Failure("설정 파일 생성 실패") }
    try JSONEncoder().encode(self).write(to: temp)
    guard rename(temp.path, root.appending(path: "Sync.json").path) == 0 else {
      throw SyncClient.Failure("설정 저장 실패")
    }
  }
}

@MainActor final class SyncStatus: ObservableObject {
  @Published var busy = false
  @Published var config: SyncConfig?
  @Published var message = "이 Mac에 저장"
  @Published var lastSuccess = UserDefaults.standard.object(forKey: "lastSyncSuccess") as? Date {
    didSet { UserDefaults.standard.set(lastSuccess, forKey: "lastSyncSuccess") }
  }
}

extension Workspace {
  func showSettings() {
    guard Session.demo == nil else { return }
    openPreferences()
  }
  func openPreferences() {
    if let settingsWindow, settingsWindow.isVisible {
      settingsWindow.makeKeyAndOrderFront(nil)
      return
    }
    let panel = NSWindow(contentViewController: NSHostingController(rootView: Preferences(workspace: self)))
    panel.styleMask = [.titled, .closable]
    panel.title = "Inkblot 설정"
    panel.isReleasedWhenClosed = false
    panel.center()
    settingsWindow = panel
    panel.makeKeyAndOrderFront(nil)
  }
}

@MainActor private struct Preferences: View {
  unowned let workspace: Workspace
  @ObservedObject var status: SyncStatus
  @ObservedObject var updates = Updates.shared
  @State var address: String
  @State var token: String
  @State var enabled: Bool
  @State var result = ""
  @State var testing = false

  init(workspace: Workspace) {
    self.workspace = workspace
    status = workspace.syncStatus
    let config = workspace.syncStatus.config
    _address = State(initialValue: config?.endpoint.absoluteString ?? "")
    _token = State(initialValue: config?.token ?? "")
    _enabled = State(initialValue: config?.active ?? false)
  }

  private var changed: Bool {
    address != (status.config?.endpoint.absoluteString ?? "")
      || token != (status.config?.token ?? "") || enabled != (status.config?.active ?? false)
  }

  private func draft() throws -> SyncConfig {
    var value = address.trimmingCharacters(in: .whitespacesAndNewlines)
    if value != status.config?.endpoint.absoluteString {
      while value.last == "/" { value.removeLast() }
    }
    guard let url = URL(string: value, encodingInvalidCharacters: false) else {
      throw SyncClient.Failure("서버 주소를 확인하세요.")
    }
    return SyncConfig(endpoint: url, token: token.trimmingCharacters(in: .whitespacesAndNewlines),
                      enabled: enabled)
  }

  var body: some View {
    Form {
      Section("개인 서버") {
        Toggle("동기화", isOn: $enabled)
        Text("켜고 저장하면 휴지통과 첨부를 포함한 전체 보관함을 서버와 병합합니다.")
          .font(.callout).foregroundStyle(.secondary)
        TextField("서버 주소", text: $address, prompt: Text("https://sync.example.com"))
          .disabled(testing).onChange(of: address) { result = "" }
        SecureField("토큰", text: $token)
          .disabled(testing).onChange(of: token) { result = "" }
        HStack {
          Button(testing ? "확인 중…" : "연결 테스트") {
            testing = true
            result = ""
            Task {
              defer { testing = false }
              do {
                try await draft().client(workspace.syncRoot).testConnection()
                result = "연결 성공"
              } catch { result = error.localizedDescription }
            }
          }.disabled(testing)
          Spacer()
          Button("저장") {
            do {
              let config = try draft()
              try workspace.configure(config, save: true)
              address = config.endpoint.absoluteString
              token = config.token
              result = "설정을 저장했습니다."
            } catch { result = error.localizedDescription }
          }.disabled(!changed || status.busy || testing).keyboardShortcut(.defaultAction)
        }
        if !result.isEmpty { Text(result).font(.callout) }
        LabeledContent("상태", value: status.message)
        LabeledContent("마지막 성공", value: status.lastSuccess?.formatted(date: .numeric, time: .standard) ?? "없음")
        Button("지금 동기화") { workspace.syncNow() }
          .disabled(changed || status.config?.active != true || status.busy || testing)
      }
      Section("앱 업데이트") {
        Toggle("자동 다운로드 및 종료 시 설치", isOn: $updates.automatic)
        Button(updates.status) { updates.check(manual: true) }
      }.disabled(updates.busy)
    }.formStyle(.grouped).frame(width: 500, height: 570)
  }
}
