import IOSurface
import Metal
import SceneKit
import WingsuitCore

/// Turns a 3D object into pictures, away from the main thread.
///
/// Everything mutable is touched on `queue` only.
final class SpatialPainter: @unchecked Sendable {
  struct Picture: @unchecked Sendable {
    let surface: IOSurface
  }

  /// Vertical opening of the camera. Narrow enough to keep parallel edges calm.
  private static let opening = 28.0
  private static let samples = 4

  /// One for all objects. When several start painting at the same moment, SceneKit mixes up their
  /// light, and red comes out as dark green.
  private static let queue = DispatchQueue(
    label: "dev.wingsuit.overlay.spatial", qos: .userInteractive)
  private let commands: any MTLCommandQueue
  private lazy var renderer = makeRenderer()
  private let scene = SCNScene()
  private let turntable = SCNNode()
  private let camera = SCNNode()
  /// Used in turn, so the one on screen is never painted over.
  private var surfaces: [(surface: IOSurface, texture: any MTLTexture)] = []
  private var next = 0
  private var inks: (color: any MTLTexture, depth: any MTLTexture)?

  init?() {
    guard let device = MTLCreateSystemDefaultDevice(), let commands = device.makeCommandQueue()
    else { return nil }
    self.commands = commands
  }

  private func makeRenderer() -> SCNRenderer {
    let renderer = SCNRenderer(device: commands.device)
    renderer.scene = scene
    renderer.pointOfView = camera
    scene.background.contents = nil
    scene.rootNode.addChildNode(turntable)
    scene.lightingEnvironment.contents = Self.sky
    scene.lightingEnvironment.intensity = 1.1
    light()
    return renderer
  }

  private func light() {
    let lens = SCNCamera()
    lens.fieldOfView = Self.opening
    camera.camera = lens
    scene.rootNode.addChildNode(camera)

    let sun = SCNNode()
    sun.light = SCNLight()
    sun.light?.type = .directional
    sun.light?.intensity = 900
    sun.light?.castsShadow = true
    sun.light?.shadowMapSize = CGSize(width: 2048, height: 2048)
    sun.light?.shadowSampleCount = 12
    sun.light?.shadowRadius = 5
    sun.light?.shadowColor = CGColor(gray: 0, alpha: 0.42)
    sun.simdPosition = SIMD3(-3, 5, 5)
    sun.simdLook(at: .zero)
    scene.rootNode.addChildNode(sun)
  }

  /// A plain studio: bright above, a soft window on one side, dim below. Metal needs something to
  /// mirror.
  private static let sky: CGImage? = {
    let (width, height) = (128, 64)
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
      for x in 0..<width {
        let up = 1 - Double(y) / Double(height - 1)
        let across = (Double(x) / Double(width) - 0.3) * 9
        let window = exp(-across * across) * exp(-pow((up - 0.66) * 6, 2))
        let light = min(1, 0.26 + 0.5 * up * up * (3 - 2 * up) + 0.6 * window)
        let start = (y * width + x) * 4
        pixels[start] = UInt8(light * 250)
        pixels[start + 1] = UInt8(light * 252)
        pixels[start + 2] = UInt8(min(1, light * 1.02) * 255)
      }
    }
    guard let data = CGDataProvider(data: Data(pixels) as CFData),
      let space = CGColorSpace(name: CGColorSpace.sRGB)
    else { return nil }
    return CGImage(
      width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
      space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
      provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
  }()

  // MARK: The object

  func build(_ parts: [SpatialModel.Part]) {
    Self.queue.async { [self] in
      change {
        _ = renderer
        for node in turntable.childNodes { node.removeFromParentNode() }
        let solids = parts.map(Solids.node)
        let (center, radius) = Solids.ball(around: solids)
        for node in solids {
          node.simdPosition -= center
          turntable.addChildNode(node)
        }
        // From here the whole ball around the object fits, so no turn ever cuts it off.
        let distance = Double(radius) / sin(Self.opening / 2 * .pi / 180) * 1.02
        camera.simdPosition = SIMD3(0, 0, Float(distance))
        camera.camera?.zNear = max(distance - Double(radius) * 1.2, distance * 0.01)
        camera.camera?.zFar = distance + Double(radius) * 1.2
      }
    }
  }

  /// What's changed in a scene is kept by the thread that did it, and a queue may go on with another one. Whatever hasn't been handed over by then is
  /// missing in the next picture: without its light, red comes out as dark green.
  private func change(_ work: () -> Void) {
    SCNTransaction.begin()
    SCNTransaction.animationDuration = 0
    SCNTransaction.disableActions = true
    work()
    SCNTransaction.commit()
    SCNTransaction.flush()
  }

  // MARK: Pictures

  /// Nil when there's nothing to paint with, for example after the graphics card is gone.
  func picture(around: Double, tilt: Double, side: Int) async -> Picture? {
    await withCheckedContinuation { continuation in
      Self.queue.async { [self] in
        let across = simd_quatf(angle: Float(around * .pi / 180), axis: SIMD3(0, 1, 0))
        let over = simd_quatf(angle: Float(tilt * .pi / 180), axis: SIMD3(1, 0, 0))
        change { turntable.simdOrientation = over * across }
        guard let target = target(side: side), let inks, let buffer = commands.makeCommandBuffer()
        else { return continuation.resume(returning: nil) }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = inks.color
        pass.colorAttachments[0].resolveTexture = target.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = inks.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        renderer.render(
          atTime: 0, viewport: CGRect(x: 0, y: 0, width: side, height: side),
          commandBuffer: buffer, passDescriptor: pass)
        let picture = Picture(surface: target.surface)
        buffer.commit()
        // All objects share their shaders and their light, and SceneKit hands both on before they're ready. So one picture is done before the next begins:
        // a few milliseconds each, and nothing comes out dark green.
        buffer.waitUntilCompleted()
        continuation.resume(returning: buffer.status == .completed ? picture : nil)
      }
    }
  }

  private func target(side: Int) -> (surface: IOSurface, texture: any MTLTexture)? {
    if surfaces.first?.texture.width != side {
      surfaces = (0..<3).compactMap { _ in surface(side: side) }
      inks = memory(side: side)
      next = 0
    }
    guard surfaces.count == 3 else { return nil }
    next = (next + 1) % 3
    return surfaces[next]
  }

  private func surface(side: Int) -> (surface: IOSurface, texture: any MTLTexture)? {
    guard
      let surface = IOSurface(properties: [
        .width: side, .height: side, .bytesPerElement: 4,
        .pixelFormat: kCVPixelFormatType_32BGRA,
      ])
    else { return nil }
    if let space = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList() {
      IOSurfaceSetValue(surface, kIOSurfaceColorSpace, space)
    }
    let description = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm_srgb, width: side, height: side, mipmapped: false)
    description.usage = [.renderTarget, .shaderRead]
    guard
      let texture = commands.device.makeTexture(
        descriptor: description, iosurface: surface, plane: 0)
    else { return nil }
    return (surface, texture)
  }

  private func memory(side: Int) -> (color: any MTLTexture, depth: any MTLTexture)? {
    func texture(_ format: MTLPixelFormat) -> (any MTLTexture)? {
      let description = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: format, width: side, height: side, mipmapped: false)
      description.textureType = .type2DMultisample
      description.sampleCount = Self.samples
      description.usage = .renderTarget
      description.storageMode = .private
      return commands.device.makeTexture(descriptor: description)
    }
    guard let color = texture(.bgra8Unorm_srgb), let depth = texture(.depth32Float) else {
      return nil
    }
    return (color, depth)
  }
}
