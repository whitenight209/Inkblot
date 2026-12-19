import SwiftUI

/// The progress panel occupies the editor only. A fast cache hit must not
/// replace it in the same AppKit update that paints the selected row.
@MainActor final class OpeningIndicator: NSView {
  private let spinner = NSProgressIndicator()
  private let caption = NSTextField(labelWithString: "메모 불러오는 중…")
  private var pending: (() -> Void)?
  private(set) var presented = false

  init(frame: NSRect, preview: Bool = false) {
    super.init(frame: frame)
    autoresizingMask = [.width, .height]
    wantsLayer = true
    spinner.style = .spinning
    spinner.controlSize = .regular
    spinner.startAnimation(nil)
    if preview { caption.stringValue = "미리보기 불러오는 중…" }
    caption.font = .systemFont(ofSize: 13, weight: .medium)
    caption.textColor = .secondaryLabelColor
    let group = NSStackView(views: [spinner, caption])
    group.orientation = .vertical
    group.alignment = .centerX
    group.spacing = 10
    group.translatesAutoresizingMaskIntoConstraints = false
    addSubview(group)
    NSLayoutConstraint.activate([
      spinner.widthAnchor.constraint(equalToConstant: 28),
      spinner.heightAnchor.constraint(equalToConstant: 28),
      group.centerXAnchor.constraint(equalTo: centerXAnchor),
      group.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
    setAccessibilityLabel(caption.stringValue)
  }

  required init?(coder: NSCoder) { nil }

  override func draw(_ dirtyRect: NSRect) {
    NSColor.textBackgroundColor.setFill()
    dirtyRect.fill()
    guard !presented else { return }
    presented = true
    #if DEBUG
      Self.onDisplay?(self)
    #endif
    if let pending {
      self.pending = nil
      DispatchQueue.main.async { pending() }
    }
  }

  #if DEBUG
    var visibleAndCentered: Bool {
      let rect = spinner.convert(spinner.bounds, to: self)
      return presented && window != nil && !isHiddenOrHasHiddenAncestor && rect.width > 20
        && visibleRect.contains(rect) && abs(rect.midX - bounds.midX) < 2
        && abs(rect.midY - bounds.midY) < 32 && !caption.stringValue.isEmpty
    }
    static var onDisplay: ((OpeningIndicator) -> Void)?
  #endif

  func afterDisplay(_ action: @escaping () -> Void) {
    if presented {
      action()
    } else {
      pending = action
      needsDisplay = true
    }
  }

  func cancel() {
    pending = nil
    spinner.stopAnimation(nil)
    removeFromSuperview()
  }
}

struct PreviewOpeningIndicator: NSViewRepresentable {
  let displayed: () -> Void

  func makeNSView(context: Context) -> OpeningIndicator {
    let panel = OpeningIndicator(frame: .zero, preview: true)
    panel.afterDisplay(displayed)
    return panel
  }
  func updateNSView(_ panel: OpeningIndicator, context: Context) {}
}
