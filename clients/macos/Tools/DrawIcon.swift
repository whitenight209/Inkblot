import AppKit
import ImageIO

// Package one shared illustration in the macOS mask and the Android launcher tile.
let source = URL(fileURLWithPath: "../Artwork/Thoth.png")
let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(source as CFURL, nil)!, 0, nil)!
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
func render(_ url: URL, pixels: Int, scale: Int, mac: Bool) {
  let g = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  g.interpolationQuality = .high
  let side = CGFloat(pixels)
  let bounds = CGRect(x: 0, y: 0, width: side, height: side)
  let tile = mac ? bounds.insetBy(dx: side * 0.095, dy: side * 0.095) : bounds
  if mac {
    let path = CGPath(roundedRect: tile, cornerWidth: side * 0.18, cornerHeight: side * 0.18, transform: nil)
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -side * 0.015), blur: side * 0.025)
    g.addPath(path)
    g.fillPath()
    g.restoreGState()
    g.addPath(path)
    g.clip()
  }
  g.draw(image, in: tile)
  let dst = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
  CGImageDestinationAddImage(dst, g.makeImage()!,
    [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale] as CFDictionary)
  precondition(CGImageDestinationFinalize(dst))
}
for n in [16, 32, 128, 256, 512] {
  for scale in 1...2 {
    let suffix = scale == 2 ? "@2x" : ""
    let url = directory.appendingPathComponent("icon_\(n)x\(n)\(suffix).png")
    render(url, pixels: n * scale, scale: scale, mac: true)
  }
}
render(URL(fileURLWithPath: CommandLine.arguments[2]), pixels: 432, scale: 1, mac: false)
