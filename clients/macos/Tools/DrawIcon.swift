// Inkblot application artwork. Coordinates use a 1024-unit, top-left canvas.
import AppKit
import ImageIO

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func ink(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
  CGColor(colorSpace: rgb, components: [16, 8, 0].map { CGFloat((hex >> $0) & 255) / 255 } + [a])!
}
func tile(_ y: CGFloat) -> CGPath {
  let p = CGMutablePath()
  p.move(to: CGPoint(x: 512, y: y))
  func c(_ x: CGFloat, _ b: CGFloat, _ u: CGFloat, _ v: CGFloat, _ i: CGFloat, _ j: CGFloat) {
    p.addCurve(
      to: CGPoint(x: i, y: y + j), control1: CGPoint(x: x, y: y + b),
      control2: CGPoint(x: u, y: y + v))
  }
  c(839, 0, 924, 0, 924, 230)
  p.addLine(to: CGPoint(x: 924, y: y + 570))
  c(924, 800, 839, 800, 512, 800)
  c(185, 800, 100, 800, 100, 570)
  p.addLine(to: CGPoint(x: 100, y: y + 230))
  c(100, 0, 185, 0, 512, 0)
  p.closeSubpath()
  return p
}
func render(_ points: Int, _ scale: Int, _ directory: URL, foreground: Bool = false) throws {
  let pixels = points * scale
  let tiny = points <= 32
  let s = CGFloat(pixels) / 1024
  let g = CGContext(
    data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
    space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  g.translateBy(x: 0, y: CGFloat(pixels))
  g.scaleBy(x: s, y: -s)
  func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
  func gradient(_ path: CGPath, _ colors: [CGColor], _ a: CGPoint, _ b: CGPoint) {
    g.saveGState()
    g.addPath(path)
    g.clip()
    g.drawLinearGradient(
      CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!,
      start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    g.restoreGState()
  }
  func fill(_ path: CGPath, _ color: CGColor) {
    g.setFillColor(color)
    g.addPath(path)
    g.fillPath()
  }
  func shadow(_ path: CGPath, _ dy: CGFloat, _ blur: CGFloat, _ color: CGColor) {
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -dy * s), blur: blur * s, color: color)
    fill(path, color)
    g.restoreGState()
  }
  func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil)
  }
  if !foreground {
    shadow(tile(126), 14, 25, ink(0x150d38, 0.53))
    gradient(tile(126), [ink(0xdc963c), ink(0xffdc89), ink(0xc97b24)], pt(100, 800), pt(940, 910))
    if !tiny {
      gradient(tile(117), [ink(0xfff9e4), ink(0xe9c289)], pt(100, 860), pt(930, 880))
      gradient(tile(110), [ink(0xe6c18e), ink(0xffedc6), ink(0xd6ad72)], pt(100, 890), pt(920, 890))
    }
    gradient(tile(98), [ink(0xffffff), ink(0xfffcf3), ink(0xf5e8cf)], pt(440, 120), pt(590, 924))
    if !tiny {
      g.saveGState()
      g.addPath(tile(98))
      g.clip()
      for y in stride(from: 328, through: 768, by: 88) {
        g.setFillColor(ink(0x947746, 0.14))
        g.fill(CGRect(x: 100, y: y, width: 824, height: 4))
      }
      g.restoreGState()
    }
  }
  g.saveGState()
  if tiny {
    g.translateBy(x: 512, y: 505)
    g.scaleBy(x: 1.12, y: 1.12)
    g.translateBy(x: -512, y: -505)
  }
  let drop = CGMutablePath()
  drop.move(to: pt(500, 204))
  drop.addQuadCurve(to: pt(530, 204), control: pt(515, 185))
  drop.addCurve(to: pt(749, 571), control1: pt(607, 309), control2: pt(749, 415))
  drop.addCurve(to: pt(512, 804), control1: pt(749, 702), control2: pt(648, 804))
  drop.addCurve(to: pt(275, 571), control1: pt(375, 804), control2: pt(275, 703))
  drop.addCurve(to: pt(500, 204), control1: pt(275, 426), control2: pt(421, 309))
  drop.closeSubpath()
  shadow(drop, 13, 20, ink(0x241364, 0.55))
  gradient(
    drop, [ink(0x43cfff), ink(0x336bfa), ink(0x4434d8), ink(0x1d105d)], pt(333, 286), pt(631, 750))
  g.saveGState()
  g.addPath(drop)
  g.clip()
  let wave = CGMutablePath()
  wave.move(to: pt(222, 530))
  wave.addCurve(to: pt(771, 395), control1: pt(406, 829), control2: pt(722, 619))
  wave.addLine(to: pt(789, 860))
  wave.addLine(to: pt(203, 860))
  wave.closeSubpath()
  gradient(wave, [ink(0x090b42), ink(0x3d1aaf), ink(0xb466ff)], pt(395, 762), pt(745, 535))
  if !tiny {
    let gleam = CGMutablePath()
    gleam.move(to: pt(321, 580))
    gleam.addCurve(to: pt(491, 254), control1: pt(299, 472), control2: pt(414, 343))
    gleam.addCurve(to: pt(321, 580), control1: pt(401, 389), control2: pt(359, 413))
    gradient(
      gleam, [ink(0xffffff, 0), ink(0xffffff, 0.74), ink(0xffffff, 0)], pt(470, 255), pt(322, 577))
  }
  let nib = CGMutablePath()
  nib.move(to: pt(512, 381))
  nib.addLine(to: pt(665, 643))
  nib.addQuadCurve(to: pt(611, 837), control: pt(604, 734))
  nib.addLine(to: pt(413, 837))
  nib.addQuadCurve(to: pt(359, 643), control: pt(420, 734))
  nib.closeSubpath()
  shadow(nib, -4, 13, ink(0x120e63, 0.55))
  gradient(nib, [ink(0xffffff), ink(0xfffdf2), ink(0xffe9ad)], pt(512, 505), pt(512, 840))
  let slit: CGFloat = tiny ? 28 : 13
  g.setFillColor(ink(0x242080))
  g.fill(CGRect(x: 512 - slit / 2, y: 388, width: slit, height: 206))
  fill(dot(512, 595, tiny ? 46 : 34), ink(0x242080))
  if !tiny {
    g.addPath(nib)
    g.clip()
    g.setFillColor(ink(0xe6a44a))
    g.fill(CGRect(x: 404, y: 752, width: 216, height: 12))
  }
  g.restoreGState()
  gradient(dot(738, 322, 44), [ink(0x8291ff), ink(0x3424ae)], pt(702, 288), pt(747, 371))
  if !tiny { fill(dot(795, 241, 19), ink(0x4430ca)) }
  g.restoreGState()
  let suffix = scale == 2 ? "@2x" : ""
  let url = foreground ? directory : directory.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
  let dst = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
  CGImageDestinationAddImage(
    dst, g.makeImage()!,
    [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale] as CFDictionary)
  precondition(CGImageDestinationFinalize(dst))
}
for n in [16, 32, 128, 256, 512] {
  for scale in 1...2 { try render(n, scale, URL(fileURLWithPath: CommandLine.arguments[1])) }
}

// Android supplies the paper background and masks the foreground at launch.
if CommandLine.arguments.count > 2 {
  try render(432, 1, URL(fileURLWithPath: CommandLine.arguments[2]), foreground: true)
}
