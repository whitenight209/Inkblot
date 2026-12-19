#if DEBUG
  import SwiftUI

  struct CardProbe: NSViewRepresentable {
    final class Marker: NSView {
      var role = ""
      override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    let label: String
    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) { view.role = label }
  }
  extension Workspace {
    @MainActor func visualRegression(reopened: Bool) async {
      guard isRegression, let dir = Session.demo else { exit(96) }
      var toggle = Embed.starter(.toggle)
      toggle.detail = "접힌 내용 **검사**"
      let body =
        "# 연결 검사\n위 문단\n" + toggle.source + "\n---\n아래 문단\n" + Embed.starter(.diagram).source + "\n"
      let locked = "# 게시\n" + body
      func wait() async { try? await Task.sleep(for: .milliseconds(480)) }
      if !reopened {
        create(body: locked)
        try! store.transition(selection!, from: .draft)
        create(body: body)
      } else {
        selection = db.notes.first { $0.body == body }?.id
      }
      await wait()
      guard let view = controller.view as? RichView, let win = view.window,
        let root = win.contentView, win.isVisible, current?.body == body
      else { exit(97) }
      NSLog("Visual dir %@", dir.path)
      func markers(_ v: NSView) -> [CardProbe.Marker] {
        if let m = v as? CardProbe.Marker { return [m] }
        return v.subviews.flatMap { markers($0) }
      }
      var ok = true
      func inspect(_ label: String) {
        root.layoutSubtreeIfNeeded()
        win.displayIfNeeded()
        let all = markers(root)
        let nodes = all.filter { $0.role.hasPrefix("node-") }.map(\.role)
        guard let line = all.first(where: { $0.role == "line" }),
          let card = all.first(where: { $0.role == "ruleCard" })
        else {
          NSLog("missing line")
          exit(98)
        }
        let visible = line.convert(line.bounds, to: root).intersection(root.bounds)
        let width = visible.width
        let good =
          nodes.count == 4 && Set(nodes).count == 4 && width > card.bounds.width * 0.7
          && visible.height >= 1 && width > 200
        NSLog(
          "Visual %@ line %.1f x %.1f visible %.1f / %.1f nodes %@ ok %d", label, width,
          line.bounds.height, visible.width, card.bounds.width, nodes.joined(separator: ","),
          good ? 1 : 0)
        ok = ok && good
        if CommandLine.arguments.contains("--visual-only") {
          let rect = all.filter { $0.role.hasSuffix("Card") }.reduce(CGRect.null) {
            $0.union($1.convert($1.bounds, to: root))
          }.insetBy(dx: -5, dy: -10).intersection(root.bounds)
          if let bmp = root.bitmapImageRepForCachingDisplay(in: rect) {
            root.cacheDisplay(in: rect, to: bmp)
            try? bmp.representation(using: .png, properties: [:])?.write(
              to: dir.appending(path: label + ".png"))
          }
        }
      }
      inspect("edit")
      guard let toggleView = view.cards.values.first(where: { $0.rootView.item.kind == .toggle })
      else { exit(132) }
      NSLog("Collapsed height %.1f", toggleView.frame.height)
      if toggleView.frame.height > 65 { exit(133) }
      func disclosure(_ node: NSView) -> DisclosureControl.Button? {
        if let button = node as? DisclosureControl.Button { return button }
        return node.subviews.compactMap { disclosure($0) }.first
      }
      func exercise(_ label: String) async {
        guard let button = disclosure(root), let before = current,
          let line = markers(root).first(where: { $0.role == "line" })
        else { exit(134) }
        let initial = line.convert(line.bounds, to: root).midY
        let caret = view.selectedRange()
        button.performClick(nil)
        await wait()
        let displacement = abs(line.convert(line.bounds, to: root).midY - initial)
        NSLog("Disclosure %@ %.1f %@", label, displacement, button.title)
        guard button.title == "접기", displacement > 55, current == before else { exit(135) }
        button.performClick(nil)
        await wait()
        guard button.title == "펼치기", abs(line.convert(line.bounds, to: root).midY - initial) < 1,
          current == before,
          label != "edit" || (view.selectedRange() == caret && toggleView.frame.height <= 65)
        else { exit(136) }
      }
      await exercise("edit")
      mode = .source
      await wait()
      guard let source = controller.view as? SourceTextView, source.string == body else {
        exit(101)
      }
      mode = .preview
      await wait()
      inspect("preview")
      await exercise("preview")
      selection = db.notes.first { $0.body == locked }?.id
      await wait()
      inspect("published")
      await exercise("published")
      insertEmbed(.divider)
      insertEmbed(.diagram)
      guard !editable, controller.embedRequest == nil, current?.body == locked,
        current?.status == .published
      else { exit(99) }
      win.appearance = NSAppearance(named: .darkAqua)
      await wait()
      inspect("dark")
      win.appearance = nil
      guard ok else { exit(100) }
      print("Visual OK", reopened ? "new process" : "first process")
    }
  }
#endif
