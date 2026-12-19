import AppKit

let app = URL(fileURLWithPath: CommandLine.arguments[1])
let bundle = Bundle(url: app)!
let name = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as! String
let icon = NSImage(contentsOf: bundle.resourceURL!.appendingPathComponent(name))!
precondition(icon.representations.count == 10)
for pt in [16, 32, 128, 256, 512] {
  for scale in 1...2 {
    let n = pt * scale
    let rep =
      icon.representations.first {
        $0.size == NSSize(width: pt, height: pt) && $0.pixelsWide == n && $0.pixelsHigh == n
      } as! NSBitmapImageRep
    func alpha(_ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)!.alphaComponent }
    precondition(
      rep.hasAlpha && alpha(0, 0) == 0 && alpha(n - 1, 0) == 0 && alpha(0, n - 1) == 0
        && alpha(n - 1, n - 1) == 0)
    precondition(alpha(n / 2, n / 2) == 1)
    print("\(pt)pt @\(scale)x \(n)px alpha OK")
  }
}
// Draw the icon returned by macOS for this particular application, at 1:1.
let system = NSWorkspace.shared.icon(forFile: app.path)
let rep = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: 720, pixelsHigh: 340, bitsPerSample: 8, samplesPerPixel: 4,
  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
for row in 0...1 {
  let y = CGFloat(row * 170)
  NSColor(white: row == 0 ? 0.13 : 0.94, alpha: 1).setFill()
  NSRect(x: 0, y: y, width: 720, height: 170).fill()
  for (i, n) in [16, 24, 32, 48, 64, 96, 128].enumerated() {
    let x = CGFloat([42, 112, 190, 280, 380, 500, 640][i])
    let d = CGFloat(n)
    system.draw(
      in: NSRect(x: x - d / 2, y: y + 92 - d / 2, width: d, height: d), from: .zero,
      operation: .sourceOver, fraction: 1)
    let label = "\(n) px" as NSString
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
      .foregroundColor: row == 0 ? NSColor.white : NSColor.black,
    ]
    label.draw(
      at: NSPoint(x: x - label.size(withAttributes: attrs).width / 2, y: y + 9),
      withAttributes: attrs)
  }
}
NSGraphicsContext.restoreGraphicsState()
try rep.representation(using: .png, properties: [:])!.write(
  to: URL(fileURLWithPath: CommandLine.arguments[2]))
