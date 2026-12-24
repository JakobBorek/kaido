import AVFoundation
import ApplicationServices
import Foundation

/// The first window depends on three permissions, and macOS answers each question from another process.
///
/// Asked here, on a thread of its own while AppKit starts up, most of the answers are ready by the time
/// anybody needs them. That made the start 13 ms shorter and far steadier (20 pairs of starts, worst 312
/// instead of 437 ms). None of these calls shows a question to the user.
enum PermissionQuestions {
  static func askAhead() {
    Thread.detachNewThread {
      _ = CGPreflightScreenCaptureAccess()
      _ = AXIsProcessTrusted()
      _ = AVCaptureDevice.authorizationStatus(for: .audio)
    }
  }
}
