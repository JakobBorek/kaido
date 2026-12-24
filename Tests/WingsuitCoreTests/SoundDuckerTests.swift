import Foundation
import Synchronization
import Testing

@testable import WingsuitCore

/// A slider like that of a MacBook, and nobody's real volume.
private final class Slider: Sendable {
  let level: Mutex<Float>
  let remembered = Mutex<Float?>(nil)
  let ducker: SoundDucker

  init(_ start: Float) {
    level = Mutex(start)
    let box = Box()
    ducker = SoundDucker(
      volume: { box.slider?.level.withLock { $0 } },
      write: { new in box.slider?.level.withLock { $0 = new } },
      remember: { new in box.slider?.remembered.withLock { $0 = new } },
      gain: { pow(10, -63.5 * (1 - $0) / 20) })
    box.set(self)
  }
  var now: Float { level.withLock { $0 } }

  private final class Box: Sendable {
    private let held = Mutex<Weak>(Weak())
    struct Weak { weak var value: Slider? }
    var slider: Slider? { held.withLock { $0.value } }
    func set(_ slider: Slider) { held.withLock { $0.value = slider } }
  }
}

/// "The music was so loud it couldn't hear me."
@Suite struct SoundDuckerTests {
  private func wait(_ what: String, _ test: () -> Bool) async {
    for _ in 0..<400 where !test() { try? await Task.sleep(for: .milliseconds(10)) }
    #expect(test(), "\(what)")
  }

  @Test func loudMusicStepsBackAndReturns() async {
    let slider = Slider(0.9)
    slider.ducker.beginListening()
    let listening = slider.now
    #expect(listening < 0.55 && listening > 0.3, "about as loud as a voice: \(listening)")
    #expect(slider.remembered.withLock { $0 } == 0.9, "for the case of a crash")
    slider.ducker.lower(for: .milliseconds(60))
    #expect(slider.now < listening - 0.15 && slider.ducker.isLow)
    await wait("back to listening") { abs(slider.now - listening) < 0.01 }
    #expect(!slider.ducker.isLow)
    slider.ducker.endListening()
    await wait("the user's own level") { abs(slider.now - 0.9) < 0.005 }
    await wait("nothing left to repair") { slider.remembered.withLock { $0 } == nil }
  }

  @Test func quietMusicStaysAsItIsUntilSomebodySpeaks() async {
    let slider = Slider(0.35)
    slider.ducker.beginListening()
    #expect(slider.now == 0.35)
    slider.ducker.lower(for: .milliseconds(40))
    #expect(slider.now < 0.3)
    await wait("back") { abs(slider.now - 0.35) < 0.005 }
  }

  @Test func speakingOnKeepsItLow() async {
    let slider = Slider(0.8)
    for _ in 0..<6 {
      slider.ducker.lower(for: .milliseconds(120))
      try? await Task.sleep(for: .milliseconds(40))
      #expect(slider.ducker.isLow)
    }
    await wait("back") { abs(slider.now - 0.8) < 0.005 }
  }

  @Test func theUsersOwnHandWins() async {
    let slider = Slider(0.8)
    slider.ducker.lower(for: .milliseconds(60))
    slider.level.withLock { $0 = 0.6 }
    try? await Task.sleep(for: .milliseconds(900))
    #expect(slider.now == 0.6, "nobody turns it back over their head")
    slider.ducker.lower(for: .milliseconds(5000))
    slider.ducker.end()
    #expect(abs(slider.now - 0.6) < 0.005, "at once, so \"louder\" starts from the right place")
  }
}
