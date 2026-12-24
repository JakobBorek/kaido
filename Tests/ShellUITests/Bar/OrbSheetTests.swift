import AppKit
import Metal
import QuartzCore
import Testing

@testable import ShellUI

/// WINGSUIT_ORB_SHEET=1 writes build/orb-sheet.png: every phase, one row, ten moments of its movement,
/// on a light and a dark ground. Rendered off screen, so it needs no permission.
@MainActor
@Suite(
  .enabled(
    if: ProcessInfo.processInfo.environment["WINGSUIT_ORB_SHEET"] != nil, "a picture to look at"))
struct OrbSheetTests {
  @Test func draw() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let (side, scale, moments) = (96, 2, 10)
    let phases = ShellPhase.allCases
    let (cell, width) = (side * scale, side * scale * moments)
    let height = cell * phases.count * 2
    let sheet = try #require(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
          | CGBitmapInfo.byteOrder32Little.rawValue))
    let queue = try #require(device.makeCommandQueue())
    for (row, (phase, isDark)) in phases.flatMap({ [($0, false), ($0, true)] }).enumerated() {
      let view = DropView()
      view.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
      view.frame = CGRect(x: 0, y: 0, width: side, height: side)
      view.viewDidChangeBackingProperties()
      view.show(.look(for: phase), isStill: false, size: CGFloat(side) / 2)
      let ground = CALayer()
      ground.frame = CGRect(x: 0, y: 0, width: cell, height: cell)
      ground.backgroundColor =
        isDark ? CGColor(gray: 0.12, alpha: 1) : CGColor(gray: 0.96, alpha: 1)
      let drop = try #require(view.layer)
      drop.removeFromSuperlayer()
      drop.anchorPoint = .zero
      drop.position = .zero
      drop.bounds = CGRect(x: 0, y: 0, width: side, height: side)
      drop.transform = CATransform3DMakeScale(CGFloat(scale), CGFloat(scale), 1)
      ground.addSublayer(drop)

      let description = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm, width: cell, height: cell, mipmapped: false)
      description.usage = [.renderTarget, .shaderRead]
      description.storageMode = .shared
      let texture = try #require(device.makeTexture(descriptor: description))
      let renderer = CARenderer(
        mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
      renderer.layer = ground
      renderer.bounds = ground.frame
      // Only what has been handed over can be drawn.
      CATransaction.flush()
      let start = CACurrentMediaTime() + 0.05
      let period = max(OrbLook.look(for: phase).period, 1)
      for moment in 0..<moments {
        // The second half of the listening rows shows it with a loud voice, from low to high.
        if phase == .listening, moment >= moments / 2 {
          view.setVoice(level: 0.8, pitch: Double(moment - moments / 2) / 4)
          for _ in 0..<12 { view.step(0.02) }
          CATransaction.flush()
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        queue.makeCommandBuffer()?.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
        renderer.beginFrame(
          atTime: start + period * Double(moment) / Double(moments), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        let buffer = queue.makeCommandBuffer()
        buffer?.commit()
        buffer?.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: cell * cell * 4)
        texture.getBytes(
          &bytes, bytesPerRow: cell * 4, from: MTLRegionMake2D(0, 0, cell, cell), mipmapLevel: 0)
        let image = bytes.withUnsafeMutableBytes { pointer in
          CGContext(
            data: pointer.baseAddress, width: cell, height: cell, bitsPerComponent: 8,
            bytesPerRow: cell * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
              | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage()
        }
        if let image {
          sheet.draw(
            image,
            in: CGRect(
              x: moment * cell, y: height - (row + 1) * cell, width: cell, height: cell))
        }
      }
    }
    let picture = try #require(sheet.makeImage())
    let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appending(path: "build")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try #require(NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]))
      .write(to: folder.appending(path: "orb-sheet.png"))
  }
}
