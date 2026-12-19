import SwiftUI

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
struct Formula: View {
  let source: String
  static func symbols(_ s: String) -> String {
    s.replacing(/\\([a-zA-Z]+)/) { FormulaParser.names[String($0.1)] ?? String($0.0) }.replacing(
      /\\sqrt\{([^{}]+)\}/
    ) { "√(" + $0.1 + ")" }
  }
  var body: some View {
    switch Result(catching: { try FormulaParser.parse(source) }) {
    case .success(let part): FormulaPart(part: part, size: 21).fixedSize().padding(6)
    case .failure(let error):
      VStack(alignment: .leading) {
        Text(error.localizedDescription + " · 원문 표시").font(.caption).foregroundStyle(.orange)
        Text(verbatim: source).monospaced().textSelection(.enabled)
      }
    }
  }
}
private struct FormulaPart: View {
  let part: MathPart
  let size: CGFloat
  var body: some View {
    switch part {
    case .word(let value): Text(verbatim: value).font(.system(size: size, design: .serif))
    case .row(let terms):
      HStack(spacing: 1) {
        ForEach(terms.indices, id: \.self) { FormulaPart(part: terms[$0], size: size) }
      }
    case .root(let value):
      HStack(spacing: 0) {
        Text("√").font(.system(size: size * 1.35, design: .serif))
        FormulaPart(part: value, size: size).padding(.top, 2).overlay(alignment: .top) {
          Rectangle().frame(height: 1)
        }
      }
    case .script(let value, let up):
      FormulaPart(part: value, size: max(10, size * 0.7)).padding(up ? .bottom : .top, size * 0.72)
    case .fraction(let a, let b):
      VStack(spacing: 3) {
        FormulaPart(part: a, size: max(11, size * 0.88))
        Rectangle().frame(height: 1)
        FormulaPart(part: b, size: max(11, size * 0.88))
      }.fixedSize()
    }
  }
}
