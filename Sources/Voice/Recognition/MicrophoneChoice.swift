import AVFoundation
import CoreAudio
import IOKit
import WingsuitCore

/// Which microphone is opened: the one that's set in macOS, except with wireless headphones.
///
/// As soon as anybody opens their microphone, macOS switches them from music to phone calls, and what was playing gets thin and quiet for as
/// long as the app listens. The Mac's own microphone hears the user too, so it's taken instead, and the music stays as it is.
struct MicrophoneChoice: Sendable {
  enum Way: Sendable { case builtIn, wireless, other }
  /// The microphone that's set.
  var microphone: Way
  /// What the Mac plays through.
  var output: Way
  var hasBuiltIn: Bool
  /// Then a MacBook's microphone is switched off, and all that comes is silence.
  var isLidClosed: Bool

  var takesBuiltIn: Bool {
    microphone == .wireless && output == .wireless && hasBuiltIn && !isLidClosed
  }

  /// The Mac's own microphone, if that's the one to take. Nil leaves it at what's set.
  static func instead() -> AVCaptureDevice? {
    guard let set = AVCaptureDevice.default(for: .audio), way(of: set) == .wireless else {
      return nil
    }
    let own = builtIn()
    let choice = MicrophoneChoice(
      microphone: .wireless, output: OutputVolume.isWireless ? .wireless : .other,
      hasBuiltIn: own != nil, isLidClosed: isLidClosed)
    return choice.takesBuiltIn ? own : nil
  }

  static func builtIn() -> AVCaptureDevice? {
    AVCaptureDevice.DiscoverySession(
      deviceTypes: [.microphone], mediaType: .audio, position: .unspecified
    ).devices.first { way(of: $0) == .builtIn }
  }

  private static func way(of device: AVCaptureDevice) -> Way {
    switch UInt32(bitPattern: device.transportType) {
    case kAudioDeviceTransportTypeBuiltIn: .builtIn
    case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .wireless
    default: .other
    }
  }

  private static var isLidClosed: Bool {
    let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    guard root != 0 else { return false }
    defer { IOObjectRelease(root) }
    let state = IORegistryEntryCreateCFProperty(
      root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
    return state?.takeRetainedValue() as? Bool ?? false
  }
}

/// One certain microphone, whatever is set in macOS. An audio engine only takes the one that's set.
final class OneMicrophone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
  private let session = AVCaptureSession()
  private let hear: @Sendable ([Float], MonotonicTime) -> Void
  private let observer: NSObjectProtocol

  init(
    _ device: AVCaptureDevice, failed: @escaping @Sendable () -> Void,
    hear: @escaping @Sendable ([Float], MonotonicTime) -> Void
  ) throws {
    self.hear = hear
    observer = NotificationCenter.default.addObserver(
      forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
    ) { _ in failed() }
    super.init()
    let input = try AVCaptureDeviceInput(device: device)
    let output = AVCaptureAudioDataOutput()
    output.audioSettings = [
      AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: AudioChunk.sampleRate,
      AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
    ]
    output.setSampleBufferDelegate(
      self, queue: DispatchQueue(label: "voice.microphone", qos: .userInteractive))
    guard session.canAddInput(input), session.canAddOutput(output) else {
      throw VoiceError.noInputDevice
    }
    session.addInput(input)
    session.addOutput(output)
  }

  func start() throws {
    session.startRunning()
    guard session.isRunning else { throw VoiceError.noInputDevice }
  }

  func stop() {
    NotificationCenter.default.removeObserver(observer)
    session.stopRunning()
  }

  func captureOutput(
    _ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    var time = buffer.presentationTimeStamp
    if let clock = session.synchronizationClock {
      time = CMSyncConvertTime(time, from: clock, to: CMClockGetHostTimeClock())
    }
    let start = MonotonicTime(nanoseconds: UInt64(max(0, time.seconds) * 1e9))
    try? buffer.withAudioBufferList { list, _ in
      guard let first = list.first, let data = first.mData else { return }
      let count = Int(first.mDataByteSize) / MemoryLayout<Float>.size
      let samples = data.bindMemory(to: Float.self, capacity: count)
      hear(
        UnsafeBufferPointer(start: samples, count: count).map {
          $0.isFinite ? min(1, max(-1, $0)) : 0
        }, start)
    }
  }
}
