import SwiftUI

extension Workspace {
  func bodyBinding(_ n: Note) -> Binding<String> {
    Binding(
      get: { store.db.notes.first { $0.id == n.id }?.body ?? n.body },
      set: { value in
        guard n.canEdit else { return }
        store.editContent(n.id) { note in
          guard !note.body.utf8.elementsEqual(value.utf8) else { return }
          note.body = value
          note.updated = Date()
        }
      })
  }

  func publicationBar(_ n: Note) -> some View {
    let status = n.status
    return HStack(spacing: 8) {
      Label(status.title, systemImage: status.icon)
        .font(.caption.weight(.semibold)).fixedSize()
        .foregroundStyle(status == .published ? Color.green : Color.secondary)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(
          status == .published ? Color.green.opacity(0.10) : Color.secondary.opacity(0.08),
          in: Capsule()
        )
        .help(status == .published ? "이 Mac에서만 게시됨 · 읽기 전용" : "편집 중 · 자동 저장")
      Spacer(minLength: 2)
      ViewThatFits(in: .horizontal) {
        Text(n.updated.formatted(date: .long, time: .shortened)).fixedSize()
        Text(n.updated.formatted(date: .numeric, time: .omitted)).fixedSize()
        EmptyView()
      }.font(.callout).foregroundStyle(.secondary)
      Spacer(minLength: 2)
      if n.deleted == nil {
        Button(
          status == .draft ? "게시" : "편집으로 전환…",
          systemImage: status == .draft ? "checkmark.seal" : "square.and.pencil"
        ) {
          requestTransition(n)
        }.controlSize(.small).fixedSize()
          .help(status == .draft ? "외부 전송 없이 읽기 전용으로 전환" : "다시 편집할 수 있도록 전환")
      }
    }.padding(.horizontal, 17).padding(.vertical, 9)
  }

  @MainActor func requestTransition(_ n: Note) {
    guard selection == n.id, current?.status == n.status, current?.deleted == nil,
      controller.embedRequest == nil, media == nil
    else { return }
    if let editor = controller.view, editor.hasMarkedText() { editor.unmarkText() }
    let publish = n.status == .draft
    if !publish {
      let alert = NSAlert()
      alert.messageText = "‘\(n.title.prefix(45))’ 메모를 다시 편집할까요?"
      alert.informativeText = "게시 상태가 해제되고 라이브 편집기가 열립니다. 내용과 첨부 파일은 유지됩니다."
      alert.addButton(withTitle: "편집으로 전환")
      alert.addButton(withTitle: "취소").keyEquivalent = "\u{1b}"
      #if DEBUG
        if isRegression { respondToStatusAlert(alert) }
      #endif
      guard alert.runModal() == .alertFirstButtonReturn, selection == n.id else { return }
    }
    do {
      guard try store.transition(n.id, from: n.status) else { return }
      showFormat = false
      mode = .rich
      if !publish {
        DispatchQueue.main.async { if selection == n.id && editable { controller.focus() } }
      }
    } catch {
      message = "상태를 저장하지 못해 기존 상태를 유지했습니다. \(error.localizedDescription)"
    }
  }
}
