// Run from the project root with swift Mac/Icon.swift
import AppKit

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
  CGColor(
    colorSpace: space,
    components: [
      CGFloat(rgb >> 16) / 255, CGFloat((rgb >> 8) & 255) / 255, CGFloat(rgb & 255) / 255, alpha,
    ])!
}
func render(_ size: Int, _ file: String) throws {
  let ctx = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  let scale = CGFloat(size) / 1024
  ctx.translateBy(x: 0, y: CGFloat(size))
  ctx.scaleBy(x: scale, y: -scale)
  func layer(_ draw: () -> Void) {
    ctx.saveGState()
    draw()
    ctx.restoreGState()
  }
  func gradient(_ colors: [CGColor], _ top: CGFloat, _ bottom: CGFloat) {
    ctx.drawLinearGradient(
      CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!,
      start: CGPoint(x: 512, y: top), end: CGPoint(x: 512, y: bottom),
      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
  }
  func glow(_ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ tint: Int, _ alpha: CGFloat) {
    layer {
      ctx.translateBy(x: 512, y: y)
      ctx.scaleBy(x: rx, y: ry)
      ctx.drawRadialGradient(
        CGGradient(
          colorsSpace: space,
          colors: [color(tint, alpha), color(tint, alpha * 0.48), color(tint, 0)] as CFArray,
          locations: nil)!, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1,
        options: [])
    }
  }
  let tile = CGMutablePath()
  tile.move(to: CGPoint(x: 512, y: 100))
  for i in 0..<4 {
    let t = CGAffineTransform(translationX: 512, y: 512).rotated(by: CGFloat(i) * .pi / 2)
    tile.addLine(to: CGPoint(x: 123, y: -412).applying(t))
    tile.addCurve(
      to: CGPoint(x: 412, y: -123).applying(t), control1: CGPoint(x: 339, y: -412).applying(t),
      control2: CGPoint(x: 412, y: -339).applying(t))
  }
  tile.closeSubpath()
  layer {
    ctx.setShadow(
      offset: CGSize(width: 0, height: -14 * scale), blur: 25 * scale, color: color(0x000000, 0.36))
    ctx.addPath(tile)
    ctx.fillPath()
  }
  ctx.addPath(tile)
  ctx.clip()
  gradient([color(0x343741), color(0x18191f), color(0x0b0b10)], 100, 910)
  glow(674, 448, 358, 0xff6308, 0.26)
  ctx.addPath(tile)
  ctx.setStrokeColor(color(0xffffff, 0.15))
  ctx.setLineWidth(7)
  ctx.strokePath()
  let house = CGMutablePath()
  house.move(to: CGPoint(x: 258, y: 715))
  house.addLine(to: CGPoint(x: 258, y: 476))
  house.addQuadCurve(to: CGPoint(x: 286, y: 420), control: CGPoint(x: 258, y: 441))
  house.addLine(to: CGPoint(x: 475, y: 272))
  house.addQuadCurve(to: CGPoint(x: 549, y: 272), control: CGPoint(x: 512, y: 243))
  house.addLine(to: CGPoint(x: 738, y: 420))
  house.addQuadCurve(to: CGPoint(x: 766, y: 476), control: CGPoint(x: 766, y: 441))
  house.addLine(to: CGPoint(x: 766, y: 715))
  ctx.setLineWidth(size <= 32 ? 86 : 71)
  ctx.setLineCap(.round)
  layer {
    ctx.setShadow(
      offset: CGSize(width: 0, height: -10 * scale), blur: 14 * scale, color: color(0x000000, 0.48))
    ctx.addPath(house)
    ctx.strokePath()
  }
  layer {
    ctx.addPath(house)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    gradient([color(0xffffff), color(0xfff8ec), color(0xffcc85)], 231, 750)
  }
  glow(555, 202, 180, 0xff8800, 0.52)
  layer {
    ctx.addLines(between: [
      CGPoint(x: 443, y: 540), CGPoint(x: 581, y: 540), CGPoint(x: 710, y: 759),
      CGPoint(x: 314, y: 759),
    ])
    ctx.clip()
    gradient(
      [color(0xfff9b4), color(0xffaf1d, 0.9), color(0xff7600, 0.64), color(0xff5c00, 0.03)], 540,
      763)
  }
  glow(740, 256, 53, 0xff7d00, 0.5)
  glow(740, 170, 16, 0xffb529, 0.6)
  let lamp = CGMutablePath()
  lamp.move(to: CGPoint(x: 416, y: 522))
  lamp.addLine(to: CGPoint(x: 455, y: 440))
  lamp.addQuadCurve(to: CGPoint(x: 485, y: 422), control: CGPoint(x: 463, y: 422))
  lamp.addLine(to: CGPoint(x: 539, y: 422))
  lamp.addQuadCurve(to: CGPoint(x: 569, y: 440), control: CGPoint(x: 561, y: 422))
  lamp.addLine(to: CGPoint(x: 608, y: 522))
  lamp.addQuadCurve(to: CGPoint(x: 588, y: 550), control: CGPoint(x: 620, y: 550))
  lamp.addLine(to: CGPoint(x: 436, y: 550))
  lamp.addQuadCurve(to: CGPoint(x: 416, y: 522), control: CGPoint(x: 404, y: 550))
  layer {
    ctx.addPath(lamp)
    ctx.clip()
    gradient([color(0xffffff), color(0xffebc2), color(0xffb23a)], 422, 550)
  }
  glow(551, 133, 53, 0xffb100, 0.95)
  glow(551, 98, 27, 0xffffd3, 1)
  ctx.setFillColor(color(0xffffeb))
  ctx.fillEllipse(in: CGRect(x: 439, y: 538, width: 146, height: 18))
  let image = NSBitmapImageRep(cgImage: ctx.makeImage()!)
  try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
}
try FileManager.default.createDirectory(
  atPath: "build/AppIcon.iconset", withIntermediateDirectories: true)
for n in [16, 32, 128, 256, 512] {
  for factor in [1, 2] {
    let suffix = factor == 1 ? "" : "@2x"
    try render(n * factor, "build/AppIcon.iconset/icon_\(n)x\(n)\(suffix).png")
  }
}

// Store PNG representations in the standard ICNS container.
func chunk(_ tag: String, _ payload: Data) -> Data {
  var length = UInt32(payload.count + 8).bigEndian
  return Data(tag.utf8) + withUnsafeBytes(of: &length) { Data($0) } + payload
}
var payload = Data()
for (n, standard, retina) in [
  (16, "icp4", "ic11"), (32, "icp5", "ic12"), (128, "ic07", "ic13"), (256, "ic08", "ic14"),
  (512, "ic09", "ic10"),
] {
  for (tag, suffix) in [(standard, ""), (retina, "@2x")] {
    let path = "build/AppIcon.iconset/icon_\(n)x\(n)\(suffix).png"
    payload += chunk(tag, try Data(contentsOf: URL(fileURLWithPath: path)))
  }
}
try chunk("icns", payload).write(to: URL(fileURLWithPath: "Mac/AppIcon.icns"))
