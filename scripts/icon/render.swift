// Renders the icon's SVG files to every size macOS wants. Usage: render <assets> <iconset folder>
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 3 else { fatalError("usage: render <assets> <iconset>") }
let assets = URL(fileURLWithPath: arguments[1])
let iconset = URL(fileURLWithPath: arguments[2])

func load(_ name: String) -> NSImage {
  guard let image = NSImage(contentsOf: assets.appendingPathComponent(name)) else {
    fatalError("can't read \(name)")
  }
  return image
}

func write(_ image: NSImage, side: Int, hasShadow: Bool, to url: URL) throws {
  guard
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB),
    let context = NSGraphicsContext(bitmapImageRep: bitmap)
  else { fatalError("no bitmap") }
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = context
  context.imageInterpolation = .high
  let unit = CGFloat(side) / 1024
  if hasShadow {
    context.cgContext.setShadow(
      offset: CGSize(width: 0, height: -10 * unit), blur: 22 * unit,
      color: CGColor(gray: 0, alpha: 0.32))
  }
  context.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
  image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
  context.cgContext.endTransparencyLayer()
  NSGraphicsContext.restoreGraphicsState()
  guard let data = bitmap.representation(using: .png, properties: [:]) else { fatalError("no PNG") }
  try data.write(to: url)
}

let (large, small) = (load("AppIcon.svg"), load("AppIcon-small.svg"))
for points in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let side = points * scale
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try write(
      side <= 64 ? small : large, side: side, hasShadow: side > 32,
      to: iconset.appendingPathComponent(name))
  }
}
let glyph = load("MenuBarIcon.svg")
for scale in [1, 2] {
  try write(
    glyph, side: 18 * scale, hasShadow: false,
    to: assets.appendingPathComponent("MenuBarIcon\(scale == 2 ? "@2x" : "").png"))
}
