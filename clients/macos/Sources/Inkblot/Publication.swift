import AppKit

extension Workspace {
  func bodyBinding(_ n: Note) -> ValueLink<String> {
    ValueLink(
      get: { [store] in store.db.notes.first { $0.id == n.id }?.body ?? n.body },
      set: { [store] value in
        guard n.canEdit else { return }
        store.editContent(n.id) { note in
          guard !note.body.utf8.elementsEqual(value.utf8) else { return }
          note.body = value
          note.updated = Date()
        }
      })
  }

  @MainActor func requestTransition(_ n: Note) {
    guard selection == n.id, current?.status == n.status, current?.deleted == nil,
      controller.embedRequest == nil, media == nil
    else { return }
    if let editor = controller.view, editor.hasMarkedText() { editor.unmarkText() }
    let publish = n.status == .draft
    do {
      guard try store.transition(n.id, from: n.status) else { return }
      mode = .rich
      if !publish {
        DispatchQueue.main.async { [self] in if selection == n.id && editable { controller.focus() }
        }
      }
    } catch {
      message = "상태를 저장하지 못해 기존 상태를 유지했습니다. \(error.localizedDescription)"
    }
  }
}

@propertyWrapper struct ValueLink<Value> {
  let get: () -> Value
  let set: (Value) -> Void
  var wrappedValue: Value {
    get { get() }
    nonmutating set { set(newValue) }
  }
  var projectedValue: Self { self }
  static func constant(_ value: Value) -> Self { Self(get: { value }, set: { _ in }) }
}
