import AppKit

indirect enum MathPart: Equatable {
  case word(String)
  case row([MathPart])
  case fraction(MathPart, MathPart)
  case root(MathPart)
  case script(MathPart, Bool)
}
struct FormulaParser {
  static let names = [
    "pi": "π", "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "Delta": "Δ", "theta": "θ",
    "lambda": "λ", "mu": "μ", "sigma": "σ", "phi": "φ", "omega": "ω", "sum": "∑", "int": "∫",
    "prod": "∏", "times": "×", "cdot": "·", "div": "÷", "pm": "±", "infty": "∞", "le": "≤",
    "ge": "≥", "leq": "≤", "geq": "≥", "neq": "≠", "approx": "≈", "to": "→", "rightarrow": "→",
    "Rightarrow": "⇒", "sin": "sin", "cos": "cos", "tan": "tan", "log": "log", "ln": "ln",
    "lim": "lim", "partial": "∂", "nabla": "∇",
  ]
  var input: Substring
  var count = 0
  struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
  }
  static func parse(_ text: String) throws -> MathPart {
    guard text.utf8.count <= 4096 else { throw Problem("수식 표시 한도 4096바이트 초과") }
    var parser = Self(input: text[...])
    return try parser.row(0)
  }
  mutating func row(_ depth: Int) throws -> MathPart {
    guard depth < 10 else { throw Problem("중첩 깊이 초과") }
    var parts = [MathPart]()
    while let c = input.first {
      if c == "}" {
        guard depth > 0, !parts.isEmpty else { throw Problem("잘못된 닫는 중괄호") }
        input.removeFirst()
        return .row(parts)
      }
      let token = try atom(depth)
      if case .word(let t) = token, case .word(let prev) = parts.last {
        parts[parts.count - 1] = .word(prev + t)
      } else {
        parts.append(token)
      }
    }
    guard depth == 0 else { throw Problem("닫는 중괄호가 필요합니다") }
    return .row(parts)
  }
  mutating func group(_ depth: Int) throws -> MathPart {
    guard input.first == "{" else { throw Problem("중괄호로 묶인 인수가 필요합니다") }
    input.removeFirst()
    return try row(depth + 1)
  }
  mutating func atom(_ depth: Int) throws -> MathPart {
    count += 1
    guard count <= 512, depth < 10, let c = input.first else {
      throw Problem("인수가 없거나 표시 한도를 초과했습니다")
    }
    if c == "{" { return try group(depth) }
    input.removeFirst()
    if c == "^" || c == "_" {
      guard input.first != "}" else { throw Problem("첨자가 필요합니다") }
      return .script(try atom(depth + 1), c == "^")
    }
    guard c == "\\" else {
      if c == "$" || c == "&" || c.isNewline { throw Problem("구분자 없이 한 줄 수식을 입력하세요") }
      return .word(String(c))
    }
    let name = String(input.prefix { $0.isASCII && $0.isLetter })
    input = input.dropFirst(name.count)
    if name == "frac" {
      let a = try group(depth)
      return .fraction(a, try group(depth))
    }
    if name == "sqrt" { return .root(try group(depth)) }
    guard let symbol = Self.names[name] else { throw Problem("미지원 명령 \\" + name) }
    return .word(symbol)
  }
}
enum Formula {
  static func symbols(_ s: String) -> String {
    s.replacing(/\\([a-zA-Z]+)/) { FormulaParser.names[String($0.1)] ?? String($0.0) }.replacing(
      /\\sqrt\{([^{}]+)\}/
    ) { "√(" + $0.1 + ")" }
  }
}
extension Formula {
  @MainActor static func view(_ text: String) -> NSView {
    do { return part(try FormulaParser.parse(text), 21) } catch {
      let label = NSTextField(labelWithString: error.localizedDescription + " · 원문 표시\n" + text)
      label.isSelectable = true
      label.textColor = .systemOrange
      label.sizeToFit()
      return label
    }
  }
  @MainActor private static func part(_ token: MathPart, _ size: CGFloat) -> NSView {
    let box = FlippedView()
    func add(_ child: NSView, _ x: CGFloat, _ y: CGFloat) {
      child.setFrameOrigin(NSPoint(x: x, y: y))
      box.addSubview(child)
      box.setFrameSize(
        NSSize(
          width: max(box.frame.width, child.frame.maxX),
          height: max(box.frame.height, child.frame.maxY)))
    }
    func line(_ w: CGFloat, _ x: CGFloat, _ y: CGFloat) {
      let rule = NSBox(frame: NSRect(x: 0, y: 0, width: w, height: 2))
      rule.boxType = .separator
      add(rule, x, y)
    }
    switch token {
    case .word(let text):
      let field = NSTextField(labelWithString: text)
      field.font = .systemFont(ofSize: size)
      field.sizeToFit()
      return field
    case .row(let parts):
      let views = parts.map { part($0, size) }
      let height = views.map { $0.frame.height }.max() ?? 0
      for view in views { add(view, box.frame.width, (height - view.frame.height) / 2) }
    case .fraction(let a, let b):
      let top = part(a, max(11, size * 0.86))
      let bottom = part(b, max(11, size * 0.86))
      let width = max(top.frame.width, bottom.frame.width) + 6
      add(top, (width - top.frame.width) / 2, 0)
      line(width, 0, top.frame.height)
      add(bottom, (width - bottom.frame.width) / 2, top.frame.height + 3)
    case .root(let value):
      let inner = part(value, size)
      let root = part(.word("√"), max(size, inner.frame.height * 0.8))
      add(root, 0, 0)
      add(inner, root.frame.width, 2)
      line(inner.frame.width, root.frame.width, 0)
    case .script(let value, let up):
      add(part(value, max(10, size * 0.65)), 0, up ? 0 : size * 0.67)
      box.setFrameSize(NSSize(width: box.frame.width, height: max(box.frame.height, size * 1.5)))
    }
    return box
  }
}
