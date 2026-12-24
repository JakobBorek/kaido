import AppKit
import AudioToolbox
import CoreAudio
import WingsuitCore

protocol SoundOutput: Sendable {
  func changeVolume(by step: Float) throws
  func setVolume(to level: Float) throws
  func setMuted(_ isMuted: Bool) throws
}

/// The volume the user asks for. Needs no permission.
struct SystemSoundOutput: SoundOutput {
  func changeVolume(by step: Float) throws {
    // What's lowered only for the moment isn't what "louder" starts from.
    SoundDucker.shared.end()
    try write(min(1, max(0, try volume() + step)))
    if step > 0 { try? setMuted(false) }
  }

  func setVolume(to level: Float) throws {
    SoundDucker.shared.end()
    try write(min(1, max(0, level)))
    if level > 0 { try? setMuted(false) }
  }

  func volume() throws -> Float { try told { try OutputVolume.level() } }
  func setMuted(_ isMuted: Bool) throws { try told { try OutputVolume.setMuted(isMuted) } }
  private func write(_ level: Float) throws { try told { try OutputVolume.set(level) } }

  private func told<T>(_ body: () throws -> T) throws -> T {
    do { return try body() } catch {
      throw ActuationError.failed("This speaker sets its own volume. macOS can't change it.")
    }
  }
}
