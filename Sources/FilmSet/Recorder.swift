import AVFoundation
import AppKit
import ScreenCaptureKit

/// Records only this app's own windows, at the display's full resolution and 60 pictures a second.
@MainActor
final class Recorder: NSObject {
  private var stream: SCStream?
  private var output: SCRecordingOutput?
  private var started: CheckedContinuation<Void, Never>?
  /// It can begin before anybody waits for it.
  private var hasStarted = false
  private var ended: CheckedContinuation<Void, Never>?

  func start(_ file: URL, on screen: NSScreen) async throws {
    try? FileManager.default.removeItem(at: file)
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    let id =
      screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    guard let display = content.displays.first(where: { $0.displayID == id }),
      let own = content.applications.first(where: { $0.processID == getpid() })
    else { throw CocoaError(.fileNoSuchFile) }
    let setup = SCStreamConfiguration()
    setup.width = Int(screen.frame.width * screen.backingScaleFactor)
    setup.height = Int(screen.frame.height * screen.backingScaleFactor)
    setup.minimumFrameInterval = CMTime(value: 1, timescale: 60)
    setup.showsCursor = false
    setup.queueDepth = 8
    setup.colorSpaceName = CGColorSpace.sRGB
    let stream = SCStream(
      filter: SCContentFilter(display: display, including: [own], exceptingWindows: []),
      configuration: setup, delegate: nil)
    let recording = SCRecordingOutputConfiguration()
    recording.outputURL = file
    recording.videoCodecType = .hevc
    recording.outputFileType = .mov
    let output = SCRecordingOutput(configuration: recording, delegate: self)
    try stream.addRecordingOutput(output)
    (self.stream, self.output) = (stream, output)
    hasStarted = false
    try await stream.startCapture()
    if !hasStarted { await withCheckedContinuation { started = $0 } }
  }

  func stop() async {
    guard let stream else { return }
    await withCheckedContinuation { waiting in
      ended = waiting
      Task { try? await stream.stopCapture() }
    }
    (self.stream, output) = (nil, nil)
  }
}

extension Recorder: SCRecordingOutputDelegate {
  nonisolated func recordingOutputDidStartRecording(_ output: SCRecordingOutput) {
    Task { @MainActor in
      hasStarted = true
      started?.resume()
      started = nil
    }
  }
  nonisolated func recordingOutputDidFinishRecording(_ output: SCRecordingOutput) {
    Task { @MainActor in
      ended?.resume()
      ended = nil
    }
  }
  nonisolated func recordingOutput(_ output: SCRecordingOutput, didFailWithError error: any Error) {
    print("recording failed: \(error)")
    exit(1)
  }
}
