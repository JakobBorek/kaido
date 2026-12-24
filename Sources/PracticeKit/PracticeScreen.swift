import AppKit
import FixtureKit
import WingsuitCore
import WingsuitMocks

/// Pictures of the practice windows as the engine would get them from the real screen: only when
/// something changed, with the windows where they are. The windows draw themselves into the picture, so
/// nothing else on the user's screen is ever in it and no permission is needed.
@MainActor
final class PracticeScreen {
  let source: MockFrameSource
  private let newest: Locked<Frame>
  let display: DisplayInfo
  private let fixture: FixtureController
  private var sequence: UInt64 = 1
  private var last: Data?
  private var loop: Task<Void, Never>?

  init?(_ fixture: FixtureController) {
    guard let screen = NSScreen.screens.first else { return nil }
    self.fixture = fixture
    let frame = ScreenRect(appKitRect: screen.frame, mainDisplayHeight: screen.frame.height)
    // One pixel per point: the model gets a smaller picture anyway.
    display = DisplayInfo(
      id: 1, index: 0, name: "Practice", frame: frame, scale: 1, isMain: true)
    let newest = Locked(SyntheticFrame.make(display: display, pixelSize: display.pixelSize))
    self.newest = newest
    // Like the real stream, it begins with what's on screen right now.
    source = MockFrameSource { _ in
      var frame = newest.value
      frame.capturedAt = .now()
      return frame
    }
    takePicture()
  }

  func start() {
    loop = Task { [weak self] in
      while !Task.isCancelled {
        let start = MonotonicTime.now()
        self?.takePicture()
        // Drawing the windows happens on the main thread. It once took nearly all of it, and every
        // measurement on the practice window was too slow by that much.
        let taken = MonotonicTime.now() - start
        try? await Task.sleep(for: max(.milliseconds(33), taken * 3))
      }
    }
  }

  func stop() { loop?.cancel() }

  /// The practice window, what it shows on top, and nothing else.
  private var windows: [NSWindow] {
    guard let main = fixture.practiceWindow else { return [] }
    return [main] + main.sheets + (main.childWindows ?? [])
  }

  private func takePicture() {
    let time = MonotonicTime.now()
    let shots = windows.compactMap { window -> (CGRect, CGImage)? in
      guard window.isVisible, let view = window.contentView?.superview ?? window.contentView,
        view.bounds.width >= 1, view.bounds.height >= 1,
        // One pixel per point, not the four of a Retina display.
        let bitmap = NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width),
          pixelsHigh: Int(view.bounds.height), bitsPerSample: 8, samplesPerPixel: 4,
          hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
          bitsPerPixel: 0)
      else { return nil }
      bitmap.size = view.bounds.size
      view.cacheDisplay(in: view.bounds, to: bitmap)
      guard let image = bitmap.cgImage else { return nil }
      return (
        ScreenRect(appKitRect: window.frame, mainDisplayHeight: display.frame.height).cgRect, image
      )
    }
    guard !shots.isEmpty else { return }
    let look = shots.reduce(into: Data()) { look, shot in
      withUnsafeBytes(of: shot.0) { look.append(contentsOf: $0) }
      if let data = shot.1.dataProvider?.data as Data? { look.append(data) }
    }
    guard look != last else { return }
    last = look
    sequence += 1
    let frame = SyntheticFrame.make(
      display: display, sequence: sequence, at: time, pixelSize: display.pixelSize
    ) { context in
      for (area, image) in shots {
        context.saveGState()
        // Pictures are drawn upside down in a context whose origin is at the top.
        context.translateBy(x: area.minX, y: area.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: area.size))
        context.restoreGState()
      }
    }
    newest.value = frame
    source.push(frame)
  }
}
