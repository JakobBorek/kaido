@preconcurrency import AVFoundation
import Foundation
import Synchronization
import WingsuitCore

/// Queue one sentence at a time. Stopping replaces the request generation so a late
/// acknowledgement from an old sentence can never start the next one.
public actor Synthesizer: SpeechSynthesizing {
  private let synthesizer = AVSpeechSynthesizer()
  private nonisolated let active = Mutex(false)
  private var generation = 0
  public init() {}

  public nonisolated var isSpeaking: Bool { active.withLock { $0 } }

  public func speak(_ text: String) async {
    stop()
    let ticket = generation
    active.withLock { $0 = true }
    defer { if generation == ticket { active.withLock { $0 = false } } }
    await withTaskCancellationHandler {
      let sentences = await Task.detached(priority: .userInitiated) {
        SpokenText.sentences(text)
      }.value
      guard !sentences.isEmpty, generation == ticket, !Task.isCancelled else { return }
      let language =
        SpokenText.language(sentences.prefix(4).joined(separator: " "))
        ?? AVSpeechSynthesisVoice.currentLanguageCode()
      let voices = AVSpeechSynthesisVoice.speechVoices().filter {
        !$0.voiceTraits.contains(.isPersonalVoice) && !$0.voiceTraits.contains(.isNoveltyVoice)
      }
      for sentence in sentences {
        guard generation == ticket, !Task.isCancelled else { return }
        let utterance = AVSpeechUtterance(string: sentence)
        let code = sentence.count > 32 ? SpokenText.language(sentence) ?? language : language
        utterance.voice = Self.best(voices, language: code)
        synthesizer.speak(utterance)
        while generation == ticket && synthesizer.isSpeaking {
          do { try await Task.sleep(for: .milliseconds(16)) } catch {
            stopIfCurrent(ticket); return
          }
        }
      }
    } onCancel: {
      Task { await self.stopIfCurrent(ticket) }
    }
  }

  static func best(_ voices: [AVSpeechSynthesisVoice], language: String) -> AVSpeechSynthesisVoice?
  {
    let desired = Locale(identifier: language)
    let region = desired.region ?? Locale.current.region
    let matches = voices.filter {
      Locale(identifier: $0.language).language.languageCode == desired.language.languageCode
    }
    func rank(_ voice: AVSpeechSynthesisVoice) -> Int {
      let locale = Locale(identifier: voice.language)
      return Int(voice.quality.rawValue) * 4 + (region == locale.region ? 1 : 0)
        + (locale.language.script == desired.language.script ? 2 : 0)
    }
    return matches.max { rank($0) < rank($1) } ?? AVSpeechSynthesisVoice(language: language)
  }

  private func stopIfCurrent(_ ticket: Int) {
    if ticket == generation { stop() }
  }

  public func stop() {
    generation += 1
    synthesizer.stopSpeaking(at: .immediate)
    active.withLock { $0 = false }
  }
}
