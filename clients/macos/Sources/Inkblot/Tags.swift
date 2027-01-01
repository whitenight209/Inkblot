import AppKit

enum TagTarget {
  case folder(UUID)
  case note(UUID)
}

@MainActor final class TagCompletion: NSObject, NSTokenFieldDelegate {
  let choices: [String]
  init(_ choices: [String]) { self.choices = choices }
  func tokenField(
    _ tokenField: NSTokenField, completionsForSubstring substring: String,
    indexOfToken tokenIndex: Int, indexOfSelectedItem selectedIndex: UnsafeMutablePointer<Int>?
  ) -> [Any]? {
    let prefix = substring.drop(while: { $0 == "#" }).lowercased()
    return choices.filter { $0.lowercased().hasPrefix(prefix) }
  }
}

extension Workspace {
  var tagSuggestions: [String] {
    let defaults = visibleLibrary.folders.flatMap { $0.defaultTags ?? [] }
    return Set(listings.tags + defaults).sorted()
  }

  func setTags(_ input: [String], on target: TagTarget) throws {
    let tags = try normalizeTags(tags: input.map { $0.precomposedStringWithCanonicalMapping })
    let value = tags.isEmpty ? nil : tags
    switch target {
    case .folder(let id):
      guard !closed(id), let index = db.folders.firstIndex(where: { $0.id == id }),
        db.folders[index].defaultTags != value
      else { return }
      store.db.folders[index].defaultTags = value
    case .note(let id):
      guard let index = db.notes.firstIndex(where: { $0.id == id }),
        !closed(db.notes[index].folder), db.notes[index].deleted == nil,
        db.notes[index].assignedTags != value
      else { return }
      var note = db.notes[index]
      note.assignedTags = value
      note.updated = Date()
      store.db.notes[index] = note
    }
  }

  func editTags(_ target: TagTarget) {
    let alert = NSAlert()
    let tags: [String]
    switch target {
    case .folder(let id):
      guard !closed(id), let folder = db.folders.first(where: { $0.id == id }) else { return }
      tags = folder.defaultTags ?? []
      alert.messageText = "‘\(folder.name)’ 기본 태그"
      alert.informativeText = "이 폴더와 하위 폴더에서 새 메모를 만들 때 상위 폴더의 태그와 함께 한 번만 추가됩니다."
    case .note(let id):
      guard let note = visibleLibrary.notes.first(where: { $0.id == id && $0.deleted == nil })
      else { return }
      tags = note.assignedTags ?? []
      alert.messageText = "메모 태그 편집"
      alert.informativeText = "이 메모에만 적용됩니다. 본문에 직접 쓴 #태그는 본문에서 수정하세요."
    }
    let field = NSTokenField(frame: NSRect(x: 0, y: 0, width: 324, height: 28))
    let completion = TagCompletion(tagSuggestions)
    field.delegate = completion
    field.tokenStyle = .rounded
    field.tokenizingCharacterSet = CharacterSet(charactersIn: ",").union(.whitespacesAndNewlines)
    field.usesSingleLineMode = true
    field.cell?.isScrollable = true
    field.placeholderString = "쉼표 또는 공백으로 구분"
    field.setAccessibilityLabel("태그")
    field.objectValue = tags
    alert.accessoryView = field
    alert.addButton(withTitle: "저장")
    alert.addButton(withTitle: "취소")
    alert.layout()
    alert.window.initialFirstResponder = field
    alert.window.makeFirstResponder(field)
    field.currentEditor()?.selectedRange = NSRange(
      location: field.currentEditor()?.string.utf16.count ?? 0, length: 0)
    withExtendedLifetime(completion) {
      while alert.runModal() == .alertFirstButtonReturn {
        alert.window.makeFirstResponder(nil)
        guard let tokens = field.objectValue as? [String] else { return }
        do {
          try setTags(tokens, on: target)
          return
        } catch {
          alert.informativeText = "태그에는 문자, 숫자, 밑줄(_)과 하이픈(-)만 사용할 수 있습니다."
          alert.window.makeFirstResponder(field)
        }
      }
    }
  }

  func selectTags(_ tags: Set<String>, any: Bool) {
    let next: Scope
    if tags.count > 1 {
      next = .tags(tags, any: any)
    } else if let tag = tags.first {
      next = .tag(tag)
    } else {
      next = .all
    }
    sidebarSelection.wrappedValue = next
  }
}

// Keep the editor height stable as the window narrows. Hidden tags are editable
// through the overflow button, which also exposes the full list to VoiceOver.
@MainActor final class TagStrip: NSView {
  private var values: [String] = []
  private var chips: [NSView] = []
  private let more = ClickButton("") {}
  private let add = ClickButton("태그 편집", icon: "plus.circle") {}
  private weak var workspace: Workspace?
  private var id: UUID?
  private var readOnly = false
  override init(frame: NSRect) {
    super.init(frame: frame)
    for button in [more, add] {
      button.isBordered = false
      button.contentTintColor = .secondaryLabelColor
      button.font = .systemFont(ofSize: 12)
      button.handler = { [weak self] in
        guard let self, let id else { return }
        workspace?.editTags(.note(id))
      }
      addSubview(button)
    }
  }
  required init?(coder: NSCoder) { nil }

  func update(_ note: Note?, in w: Workspace) {
    workspace = w
    let tags = note?.assignedTags ?? []
    let disabled = note?.deleted != nil
    guard id != note?.id || tags != values || readOnly != disabled else { return }
    id = note?.id
    values = tags
    readOnly = disabled
    add.isHidden = disabled
    more.isEnabled = !disabled
    chips.forEach { $0.removeFromSuperview() }
    chips = tags.map { tag in
      let chip = NSView()
      chip.wantsLayer = true
      chip.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
      chip.layer?.cornerRadius = 10
      chip.toolTip = "#" + tag
      let label = NSTextField(labelWithString: "#" + tag)
      label.font = .systemFont(ofSize: 12, weight: .medium)
      label.textColor = .controlAccentColor
      label.lineBreakMode = .byTruncatingMiddle
      label.maximumNumberOfLines = 1
      let width = min(152, ceil(label.intrinsicContentSize.width) + 8)
      label.frame = NSRect(x: 7, y: 2, width: width, height: 16)
      chip.addSubview(label)
      chip.frame.size = NSSize(width: width + (disabled ? 8 : 21), height: 20)
      if !disabled {
        let remove = ClickButton("#\(tag) 삭제", icon: "xmark") { [weak self] in
          guard let self, let id else { return }
          try? workspace?.setTags(values.filter { $0 != tag }, on: .note(id))
        }
        remove.isBordered = false
        remove.contentTintColor = .secondaryLabelColor
        remove.image = remove.image?.withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        remove.frame = NSRect(x: width, y: 0, width: 19, height: 20)
        chip.addSubview(remove)
      }
      addSubview(chip)
      return chip
    }
    needsLayout = true
  }

  override func layout() {
    super.layout()
    var x: CGFloat = 0
    var shown = 0
    let available = bounds.width - (readOnly ? 0 : 24)
    for (index, chip) in chips.enumerated() {
      let reserve: CGFloat = index == chips.count - 1 ? 0 : 46
      chip.isHidden = shown != index || x + chip.frame.width + reserve > available
      if !chip.isHidden {
        chip.setFrameOrigin(NSPoint(x: x, y: 2))
        x += chip.frame.width + 5
        shown += 1
      }
    }
    more.isHidden = shown == chips.count
    if !more.isHidden {
      more.title = "+\(chips.count - shown)"
      more.toolTip = values.dropFirst(shown).map { "#" + $0 }.joined(separator: " ")
      more.setAccessibilityLabel(more.toolTip)
      more.frame = NSRect(x: x, y: 0, width: 42, height: 24)
      x += 44
    }
    add.frame = NSRect(x: x, y: 0, width: 24, height: 24)
  }
}
