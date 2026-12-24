import AppKit
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import Synchronization
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Perception

private func display(
  _ id: DisplayID, x: Double = 0, y: Double = 0, width: Double, height: Double, scale: Double,
  isMain: Bool = false
) -> DisplayInfo {
  DisplayInfo(
    id: id, index: 0, name: "Test", frame: ScreenRect(x: x, y: y, width: width, height: height),
    scale: scale, isMain: isMain)
}

private let layouts = [
  display(1, width: 1512, height: 982, scale: 2),
  display(2, x: 1512, width: 1920, height: 1080, scale: 1),
  display(3, x: -3440, y: -200, width: 3440, height: 1440, scale: 1),
  display(4, x: 0, y: -2560, width: 1440, height: 2560, scale: 2),
]

struct EncoderTests {
  private let encoder = FrameEncoder()

  private func size(of image: EncodedImage) throws -> PixelSize {
    let source = try #require(CGImageSourceCreateWithData(image.data as CFData, nil))
    let picture = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    return PixelSize(width: picture.width, height: picture.height)
  }

  @Test(arguments: layouts)
  func screenshotsFitAndSayWhatTheyShow(_ display: DisplayInfo) throws {
    let frame = SyntheticFrame.make(display: display, pixelSize: display.pixelSize)
    let image = try encoder.encode(frame, options: .screenshot)
    #expect(image.size.width <= 1280 && image.size.height <= 800)
    #expect(try size(of: image) == image.size)
    #expect(image.geometry.region == display.frame && image.frameSequence == frame.sequence)
    // The full image spans the display. A click at the far
    // corner must clamp inside this display, never spill onto its neighbour.
    let edge = ImagePoint(x: Double(image.size.width), y: Double(image.size.height))
    let far = image.geometry.imagePoint(
      for: ScreenPoint(x: display.frame.maxX, y: display.frame.maxY))
    #expect(abs(far.x - edge.x) < 0.01 && abs(far.y - edge.y) < 0.01)
    let corner = image.geometry.screenPoint(for: edge)
    #expect(corner == ScreenPoint(x: display.frame.maxX - 0.5, y: display.frame.maxY - 0.5))
    #expect(try image.geometry.validatedScreenPoint(for: edge) == corner)
    let outside = ImagePoint(x: edge.x + 1, y: edge.y)
    #expect(throws: ToolInputError.self) { try image.geometry.validatedScreenPoint(for: outside) }
  }

  @Test(arguments: layouts)
  func zoomsShowExactlyTheirRegion(_ display: DisplayInfo) throws {
    let frame = SyntheticFrame.make(display: display, pixelSize: display.pixelSize)
    let wanted = ScreenRect(
      x: display.frame.minX + 100.3, y: display.frame.minY + 50.7, width: 200.2, height: 120.9)
    let image = try encoder.encode(frame, options: .zoom(wanted))
    let shown = image.geometry.region
    #expect(shown.minX <= wanted.minX && shown.maxX >= wanted.maxX - 0.01)
    #expect(abs(shown.width - wanted.width) <= 2 && abs(shown.height - wanted.height) <= 2)
    #expect(try size(of: image) == image.size)
  }

  @Test func areasOutsideTheDisplayAreRefusedAndEdgesAreCut() throws {
    let screen = layouts[0]
    let frame = SyntheticFrame.make(display: screen, pixelSize: screen.pixelSize)
    #expect(throws: CaptureError.self) {
      try encoder.encode(
        frame, options: .zoom(ScreenRect(x: 5000, y: 0, width: 10, height: 10)))
    }
    let image = try encoder.encode(
      frame, options: .zoom(ScreenRect(x: 1400, y: 900, width: 500, height: 500)))
    #expect(image.geometry.region.maxX <= 1512.01 && image.geometry.region.maxY <= 982.01)
  }

  @Test func smallPicturesAreNeverBlownUp() throws {
    let small = display(9, width: 300, height: 200, scale: 1)
    let image = try encoder.encode(
      SyntheticFrame.make(display: small, pixelSize: small.pixelSize), options: .screenshot)
    #expect(image.size == PixelSize(width: 300, height: 200))
  }
}

struct HistoryTests {
  @Test func keepsTwoSecondsInOrderAndNoFullFrames() throws {
    var history = FrameHistory(seconds: 2)
    let copier = FrameCopier()
    let start = MonotonicTime(nanoseconds: 1_000_000_000)
    var original = SyntheticFrame.make(display: layouts[0])
    for step in 0..<200 {
      original.sequence = UInt64(step + 1)
      original.capturedAt = start + .milliseconds(step * 33)
      guard history.wants(original.capturedAt) else { continue }
      let copy = try #require(copier.copy(original, fitting: FrameHistory.copySize))
      #expect(
        copy.geometry.imageSize.width <= 960 && copy.geometry.region == original.geometry.region)
      history.append(copy)
    }
    let last = start + .milliseconds(199 * 33)
    let kept = history.since(start)
    #expect(kept.count > 10 && kept.count < 17)
    #expect(kept.map(\.sequence) == kept.map(\.sequence).sorted())
    #expect(kept.allSatisfy { last - $0.capturedAt <= .milliseconds(2350) })
    #expect(history.since(last - .milliseconds(500)).count < 10)
  }
}

extension MonotonicTime {
  fileprivate static func - (lhs: MonotonicTime, rhs: Duration) -> MonotonicTime {
    lhs + (.zero - rhs)
  }
}

struct DisplayTests {
  @Test func theMainDisplayIsZeroAndTheRestGoLeftToRight() {
    var shuffled = [layouts[1], layouts[3], layouts[2], layouts[0]]
    shuffled[3].isMain = true
    let numbered = DisplayManager.numbered(shuffled)
    #expect(numbered.map(\.id) == [1, 3, 4, 2] && numbered.map(\.index) == [0, 1, 2, 3])
  }

  @Test func aWindowBelongsToTheDisplayShowingMostOfIt() {
    let window = ScreenRect(x: 1300, y: 100, width: 600, height: 400)
    #expect(DisplayManager.display(holding: window, among: layouts)?.id == 2)
    let nowhere = ScreenRect(x: 90000, y: 0, width: 10, height: 10)
    #expect(DisplayManager.display(holding: nowhere, among: layouts) == nil)
  }

  @Test @MainActor func thisMacHasADisplay() async throws {
    let manager = DisplayManager()
    let displays = manager.displays()
    // A sleeping display remains online but is no longer an active capture target.
    if displays.isEmpty, CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
      #expect(await manager.activeDisplay() == nil)
      return
    }
    let main = try #require(displays.first)
    #expect(main.isMain && main.index == 0 && main.scale >= 1 && !main.frame.isEmpty)
    #expect(await manager.activeDisplay() != nil)
  }
}

private final class CountingEncoder: FrameEncoding {
  let sequences = Mutex<[UInt64]>([])
  func encode(_ frame: Frame, options: ImageEncodeOptions) throws -> EncodedImage {
    sequences.withLock { $0.append(frame.sequence) }
    return try FrameEncoder().encode(frame, options: options)
  }
}

struct PrefetcherTests {
  @Test func nothingIsCompressedTwiceOrWithoutNeed() async throws {
    let source = MockFrameSource()
    let encoder = CountingEncoder()
    let prefetcher = ScreenshotPrefetcher(source: source, encoder: encoder)
    source.push(SyntheticFrame.make(display: layouts[1], sequence: 1))
    try await Task.sleep(for: .milliseconds(50))
    #expect(encoder.sequences.withLock { $0 }.isEmpty)

    prefetcher.setActive(true)
    for sequence in 2...6 {
      source.push(SyntheticFrame.make(display: layouts[1], sequence: UInt64(sequence)))
    }
    let image = try prefetcher.latestScreenshot()
    #expect(image.frameSequence == 6)
    _ = try prefetcher.latestScreenshot()
    prefetcher.setActive(false)
    try await Task.sleep(for: .milliseconds(100))
    let sequences = encoder.sequences.withLock { $0 }
    #expect(Set(sequences).count == sequences.count && sequences.contains(6))
  }

  @Test func withoutAPictureItSaysSo() {
    let prefetcher = ScreenshotPrefetcher(source: MockFrameSource(), encoder: FrameEncoder())
    #expect(throws: CaptureError.noFrameAvailable) { try prefetcher.latestScreenshot() }
  }
}

/// Real capture of the real screen. Nothing is saved: the test only looks at sizes and times.
@Suite(
  .enabled(
    if: ProcessInfo.processInfo.environment["WINGSUIT_LIVE_TESTS"] == "1"
      && CGPreflightScreenCaptureAccess()))
struct LiveCaptureTests {
  @Test @MainActor func framesArriveAndOurOwnWindowStaysOut() async throws {
    let screen = try #require(DisplayManager().displays().first)
    let source = CaptureSource()
    try await source.start(CaptureConfiguration(displayID: screen.id))
    let frame = try #require(source.latestFrame)
    #expect(frame.geometry.region == screen.frame && frame.geometry.imageSize == screen.pixelSize)

    // A bright window of ours must not show up in the picture.
    let window = NSWindow(
      contentRect: NSRect(x: 200, y: 200, width: 300, height: 200), styleMask: .borderless,
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.level = .screenSaver
    window.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
    window.orderFrontRegardless()
    try await Task.sleep(for: .seconds(2))
    let later = try #require(source.latestFrame)
    let rect = ScreenRect(
      appKitRect: window.frame, mainDisplayHeight: Double(NSScreen.screens.first?.frame.height ?? 0)
    )
    #expect(!isMagenta(later, at: rect.center))
    window.close()
    await source.stop()
    #expect(source.latestFrame == nil && source.configuration == nil)
  }

  private func isMagenta(_ frame: Frame, at point: ScreenPoint) -> Bool {
    let buffer = frame.pixels.buffer
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { return false }
    let pixel = frame.geometry.imagePoint(for: point)
    let offset = Int(pixel.y) * CVPixelBufferGetBytesPerRow(buffer) + Int(pixel.x) * 4
    let bytes = base.advanced(by: offset).assumingMemoryBound(to: UInt8.self)
    return bytes[0] > 230 && bytes[1] < 40 && bytes[2] > 230
  }
}
