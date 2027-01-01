import AppKit

final class Choice: NSPopUpButton {
  var change: ((Int) -> Void)?
  init(_ values: [String], _ index: Int = 0) {
    super.init(frame: .zero, pullsDown: false)
    addItems(withTitles: values)
    selectItem(at: index)
    target = self
    action = #selector(changed)
  }
  required init?(coder: NSCoder) { nil }
  @objc func changed() { change?(indexOfSelectedItem) }
}
class FormPanel: NSPanel {
  let canvas = FlippedView()
  let errorLabel = NSTextField(wrappingLabelWithString: "")
  let accept = ClickButton("적용") {}
  let cancel = ClickButton("취소") {}
  var y: CGFloat = 16
  let width: CGFloat
  var problem: String {
    get { errorLabel.stringValue }
    set {
      errorLabel.stringValue = newValue
      errorLabel.toolTip = newValue
    }
  }
  var busy = false {
    didSet { canvas.subviews.compactMap { $0 as? NSControl }.forEach { $0.isEnabled = !busy } }
  }
  init(_ name: String, _ width: CGFloat) {
    self.width = width
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: width + 40, height: 400), styleMask: [.titled],
      backing: .buffered, defer: false)
    contentView = canvas
    isReleasedWhenClosed = false
    let f = NSTextField(labelWithString: name)
    f.font = .systemFont(ofSize: 17, weight: .semibold)
    f.lineBreakMode = .byTruncatingMiddle
    f.toolTip = name
    add(f, 26)
    errorLabel.font = .systemFont(ofSize: 12)
    errorLabel.textColor = .systemRed
    cancel.handler = { [weak self] in self?.dismiss() }
    cancel.keyEquivalent = "\u{1b}"
    accept.keyEquivalent = "\r"
  }
  override func cancelOperation(_ sender: Any?) { if !busy { dismiss() } }
  func dismiss() { sheetParent?.endSheet(self) }
  func add(_ v: NSView, _ height: CGFloat = 26) {
    v.frame = NSRect(x: 20, y: y, width: width, height: height)
    canvas.addSubview(v)
    y += height + 9
  }
  func row(_ controls: [NSView], _ height: CGFloat = 28) {
    let w = (width + 6) / CGFloat(controls.count)
    for (i, v) in controls.enumerated() {
      v.frame = NSRect(x: 20 + CGFloat(i) * w, y: y, width: w - 6, height: height)
      canvas.addSubview(v)
    }
    y += height + 9
  }
  func hint(_ text: String, _ height: CGFloat = 32) {
    let f = NSTextField(wrappingLabelWithString: text)
    f.font = .systemFont(ofSize: 12)
    f.textColor = .secondaryLabelColor
    add(f, height)
  }
  func finish(_ extras: [NSView] = []) {
    add(errorLabel, 32)
    var x: CGFloat = 20
    for control in extras {
      let w = max(84, control.fittingSize.width + 12)
      control.frame = NSRect(x: x, y: y, width: w, height: 28)
      canvas.addSubview(control)
      x += w + 8
    }
    var right = width + 20
    for button in [accept, cancel] where !button.isHidden {
      let w = max(82, button.intrinsicContentSize.width + 14)
      button.frame = NSRect(x: right - w, y: y, width: w, height: 28)
      canvas.addSubview(button)
      right -= w + 8
    }
    y += 38
    setContentSize(NSSize(width: width + 40, height: y + 10))
    recalculateKeyViewLoop()
  }
}
