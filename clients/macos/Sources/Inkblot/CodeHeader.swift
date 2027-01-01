import AppKit

extension SyntaxColor {
  static let displayNames = [
    "": "일반 텍스트", "swift": "Swift", "javascript": "JavaScript", "typescript": "TypeScript",
    "python": "Python", "java": "Java", "kotlin": "Kotlin", "go": "Go", "rust": "Rust",
    "c": "C", "cpp": "C++", "csharp": "C#", "ruby": "Ruby", "php": "PHP", "sql": "SQL",
    "html": "HTML", "css": "CSS", "bash": "Shell", "json": "JSON", "yaml": "YAML",
    "markdown": "Markdown"
  ]
  static func canonical(_ name: String) -> String {
    let key = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    return ["js":"javascript", "ts":"typescript", "py":"python", "rs":"rust", "kt":"kotlin",
            "c++":"cpp", "c#":"csharp", "cs":"csharp", "sh":"bash", "shell":"bash",
            "zsh":"bash", "md":"markdown", "yml":"yaml", "text":""][key] ?? key
  }
}

@MainActor final class CodeHeader: NSView {
  let language = NSPopUpButton()
  let copyButton = ClickButton("코드 복사", icon: "doc.on.doc") {}
  let deleteButton = ClickButton("코드 블록 삭제", icon: "trash") {}
  var choose: ((String) -> Void)?
  var source: (() -> String?)?

  override init(frame: NSRect) {
    super.init(frame: frame)
    language.controlSize = .small
    language.font = .systemFont(ofSize: 12, weight: .medium)
    language.isBordered = false
    language.toolTip = "구문 강조 언어"
    language.setAccessibilityLabel("코드 언어")
    for key in [""] + SyntaxColor.displayNames.keys.filter({ !$0.isEmpty }).sorted() {
      language.addItem(withTitle: SyntaxColor.displayNames[key] ?? key)
      language.lastItem?.representedObject = key
    }
    language.target = self
    language.action = #selector(changed)
    addSubview(language)
    for button in [copyButton, deleteButton] {
      button.bezelStyle = .accessoryBarAction
      button.showsBorderOnlyWhileMouseInside = true
      button.refusesFirstResponder = true
      button.contentTintColor = .secondaryLabelColor
      addSubview(button)
    }
    copyButton.handler = { [weak self] in
      guard let self, let text = source?() else { return }
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(text, forType: .string)
      copyButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "복사됨")
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
        self?.copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "코드 복사")
      }
    }
  }
  required init?(coder: NSCoder) { nil }

  func select(_ name: String) {
    let key = SyntaxColor.canonical(name)
    let title = SyntaxColor.displayNames[key] ?? name
    if language.item(withTitle: title) == nil {
      language.addItem(withTitle: title)
      language.lastItem?.representedObject = name
    }
    language.selectItem(withTitle: title)
    needsLayout = true
  }
  @objc private func changed() {
    if let key = language.selectedItem?.representedObject as? String { choose?(key) }
  }
  override func layout() {
    super.layout()
    let trailing = NSRect(x: bounds.width - 36, y: 2, width: 30, height: 26)
    deleteButton.frame = trailing
    copyButton.frame = deleteButton.isHidden ? trailing : trailing.offsetBy(dx: -36, dy: 0)
    let width = min(170, language.intrinsicContentSize.width + 6, max(0, copyButton.frame.minX - 15))
    language.frame = NSRect(x: 9, y: 4, width: width, height: 22)
  }
}
