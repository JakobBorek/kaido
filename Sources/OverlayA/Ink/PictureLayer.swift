import AppKit
import QuartzCore
import WingsuitCore

/// One layer of a free drawing. macOS turns the SVG into pixels; that happens away from the main thread,
/// because a rich picture takes a tenth of a second or two.
@MainActor
final class PictureLayer {
  let layer = CALayer()
  private let svg: String
  private let frame: CGRect
  private let scale: CGFloat
  private var painted: CGFloat = 0
  private var painting: Task<Void, Never>?

  init(svg: String, frame: CGRect, scale: CGFloat) {
    self.svg = svg
    self.frame = frame
    self.scale = scale
    MarkLayer.still {
      layer.frame = frame
      layer.contentsGravity = .resizeAspect
    }
  }

  /// Paints it as sharp as it's shown. `zoom` is how much it was enlarged since.
  func paint(zoom: Double) {
    let sharp = scale * max(1, zoom)
    guard sharp > painted * 1.15 else { return }
    painted = sharp
    painting?.cancel()
    painting = Task { [svg, size = frame.size, weak self] in
      let image = await Task.detached(priority: .userInitiated) {
        Self.image(svg, size: size, scale: sharp)
      }.value
      guard let self, !Task.isCancelled, let image else { return }
      MarkLayer.still {
        self.layer.contentsScale = sharp
        self.layer.contents = image
      }
    }
  }

  func waitUntilPainted() async { await painting?.value }

  /// Uncovers it from the top left to the bottom right, as if a hand went over the page.
  func enter(at begin: Double, lasting duration: Double) {
    let mask = CAGradientLayer()
    let (hidden, shown) = (CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 1))
    mask.frame = layer.bounds
    mask.colors = [shown, shown, hidden, hidden]
    mask.locations = [0, 1, 1.35, 1.4]
    mask.startPoint = CGPoint(x: 0, y: 0)
    mask.endPoint = CGPoint(x: 1, y: 1)
    let wipe = CABasicAnimation(keyPath: "locations")
    wipe.fromValue = [-0.4, -0.35, 0, 0.01]
    wipe.toValue = [0, 1, 1.35, 1.4]
    wipe.beginTime = begin
    wipe.duration = duration
    wipe.fillMode = .backwards
    wipe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    wipe.delegate = AnimationEnd { [weak layer, weak mask] in
      if let layer, layer.mask === mask { MarkLayer.still { layer.mask = nil } }
    }
    MarkLayer.still {
      mask.add(wipe, forKey: "wipe")
      layer.mask = mask
    }
  }

  /// Fitted into the size without distorting it.
  nonisolated static func image(_ svg: String, size: CGSize, scale: CGFloat) -> CGImage? {
    guard let picture = NSImage(data: Data(svg.utf8)), picture.size.width > 0,
      picture.size.height > 0
    else { return nil }
    // More than the largest screen has can't be seen.
    let factor = min(scale, 6000 / max(size.width, size.height, 1))
    let (width, height) = (Int(size.width * factor), Int(size.height * factor))
    guard width > 0, height > 0,
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    let fit = min(
      CGFloat(width) / picture.size.width, CGFloat(height) / picture.size.height)
    let drawn = CGSize(width: picture.size.width * fit, height: picture.size.height * fit)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    picture.draw(
      in: CGRect(
        x: (CGFloat(width) - drawn.width) / 2, y: (CGFloat(height) - drawn.height) / 2,
        width: drawn.width, height: drawn.height))
    NSGraphicsContext.restoreGraphicsState()
    return context.makeImage()
  }
}
