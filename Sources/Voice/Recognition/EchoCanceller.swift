import Accelerate
import Foundation

/// Takes out of the microphone what the Mac itself is playing: a song's words must not become a request.
///
/// The loudspeaker, the room and the microphone turn the played sound into an echo. An adaptive filter in the
/// frequency domain learns that change while it listens and subtracts the result. It's the Kalman form (Enzner and
/// Vary, 2006): it works out for itself how much to trust each new bit of sound, so it doesn't unlearn the room when
/// the user talks over the music. What the filter can't explain, such as distortion in a small loudspeaker, is
/// recognized by its loudness and silenced while nobody talks.
struct EchoCanceller: @unchecked Sendable {
  /// 10 ms.
  static let hop = 160
  private static let size = 2 * hop
  private static let bins = hop + 1
  /// How long an echo may take: 320 ms, enough for wireless loudspeakers.
  private static let partitions = 32
  private static let memory: Float = 0.9985

  // Made once and only read, which is why the whole can go from one thread to another.
  private let forward: vDSP.DiscreteFourierTransform<Float>
  private let backward: vDSP.DiscreteFourierTransform<Float>
  private var played = [Float](repeating: 0, count: size)
  /// The played sound's spectra, newest at `head`.
  private var pastRe = [[Float]](repeating: .init(repeating: 0, count: bins), count: partitions)
  private var pastIm = [[Float]](repeating: .init(repeating: 0, count: bins), count: partitions)
  private var head = 0
  private var filterRe = [[Float]](repeating: .init(repeating: 0, count: bins), count: partitions)
  private var filterIm = [[Float]](repeating: .init(repeating: 0, count: bins), count: partitions)
  /// How unsure the filter is about each value.
  private var doubt = [[Float]](repeating: .init(repeating: 1, count: bins), count: partitions)
  private var noise = [Float](repeating: 1e-3, count: bins)
  private static let turns = 2
  private var turn = 0

  // Who is it? In each range of pitch, how loud what's left usually is compared with what's played, in decibels.
  // Neighbouring tones arrive about equally loud, so this holds for a new note, too, which the filter doesn't know yet.
  /// 250 Hz to 5 kHz, where voices are. Each range is somewhat wider than the one below.
  private static let ranges: [Range<Int>] = [
    5..<8, 8..<11, 11..<15, 15..<20, 20..<26, 26..<34, 34..<44, 44..<57, 57..<74, 74..<100,
  ]
  private var usual = [Float](repeating: 0, count: ranges.count)
  private var spread = [Float](repeating: 6, count: ranges.count)
  /// The loudest the room can still be from what was played, per range.
  private var ringing = [Float](repeating: 0, count: ranges.count)
  private var left = [Float](repeating: 0, count: ranges.count)
  private var framesOfEcho = 0
  private var heardPower: Float = 0
  private var restPower: Float = 0
  /// How much of the last moments was more than the echo, 0 to 1.
  private(set) var evidence: Float = 0
  /// The last tenth of a second waits here, so a word that turns out to be the user's isn't cut off at its start.
  private var waiting = [[Float]](repeating: [Float](repeating: 0, count: hop), count: delay - 1)
  /// How late the result is, with the overlap of two bits of sound.
  static let delay = 13
  private var recent = [Float](repeating: 0, count: size)
  private var overlap = [Float](repeating: 0, count: hop)
  private var trail = [Float](repeating: 0, count: bins)
  private var gains = [Float](repeating: 1, count: bins)
  /// `usual` as a factor.
  private var leak = [Float](repeating: 0, count: ranges.count)
  /// By how much more than expected the rest of the song is turned down: gently under the user's voice.
  private static let caution: (alone: Float, talking: Float) = (6, 1.5)
  private static let floor: Float = 0.05
  private static let window = (0..<size).map { sin(.pi * (Float($0) + 0.5) / Float(size)) }
  /// Someone is talking over the music: for this many more hops nothing is silenced.
  private var talking = 0

  /// Quiet syllables follow loud ones.
  private static let hangover = 24
  /// It has heard enough of the room to judge.
  private static let schooling = 70

  init() {
    // The sizes are fixed and supported, so this can't fail.
    forward = try! vDSP.DiscreteFourierTransform(
      count: Self.size, direction: .forward, transformType: .complexComplex, ofType: Float.self)
    backward = try! vDSP.DiscreteFourierTransform(
      count: Self.size, direction: .inverse, transformType: .complexComplex, ofType: Float.self)
  }

  /// The music has been turned down for somebody who's speaking. While they do, hardly anything has to be taken away any
  /// more, and what is would mostly be their voice.
  var isLowered = false

  /// Not sure enough to let it through, but enough to turn the music down and listen more closely.
  var mayBeSomebody: Bool { talking > 0 || evidence > 0.28 }
  /// How much more than the song there has been for a tenth of a second at least, 0 to 1. Over a loud song a voice comes to 0.65 within half a second
  /// nearly always, and the song by itself eight times a minute; to 0.85 twice a minute (`VoiceLab`).
  var somebody: Float { lately.min() ?? 0 }
  private var lately = [Float](repeating: 0, count: 10)

  /// Both are `hop` samples long and belong to the same moment. Returns the microphone without the echo.
  mutating func process(microphone: [Float], played new: [Float]) -> [Float] {
    let (hop, size, bins) = (Self.hop, Self.size, Self.bins)
    played.removeFirst(hop)
    played += new
    head = (head + Self.partitions - 1) % Self.partitions
    let (re, im) = forward.transform(real: played, imaginary: [Float](repeating: 0, count: size))
    pastRe[head] = Array(re.prefix(bins))
    pastIm[head] = Array(im.prefix(bins))

    // What the echo should sound like.
    var (sumRe, sumIm) = ([Float](repeating: 0, count: bins), [Float](repeating: 0, count: bins))
    var power = [Float](repeating: 0, count: bins)
    for part in 0..<Self.partitions {
      let past = (head + part) % Self.partitions
      for bin in 0..<bins {
        let (a, b) = (pastRe[past][bin], pastIm[past][bin])
        let (c, d) = (filterRe[part][bin], filterIm[part][bin])
        sumRe[bin] += a * c - b * d
        sumIm[bin] += a * d + b * c
        power[bin] += (a * a + b * b) * doubt[part][bin]
      }
    }
    let echo = Array(inverse(sumRe, sumIm).suffix(hop))
    var rest = vDSP.subtract(microphone, echo)
    heardPower = 0.8 * heardPower + 0.2 * vDSP.meanSquare(microphone)
    restPower = 0.8 * restPower + 0.2 * vDSP.meanSquare(rest)
    if restPower > 1.5 * heardPower, restPower > 1e-7 {
      // It adds more than it takes: the loudspeaker or the volume has changed. It learns from the start.
      for part in 0..<Self.partitions {
        for bin in 0..<bins {
          (filterRe[part][bin], filterIm[part][bin], doubt[part][bin]) = (0, 0, 1)
        }
      }
      rest = microphone
      restPower = heardPower
    }
    let isOther = learn(from: rest, power)
    if let isOther {
      if isOther {
        talking = isLowered ? 2 * Self.hangover : Self.hangover
      } else if talking > 0 {
        talking -= 1
      }
    }
    waiting.append(softened(rest))
    let ready = waiting.removeFirst()
    return isOther == nil || talking > 0 ? ready : [Float](repeating: 0, count: hop)
  }

  /// Turns down each tone by as much of it as is most likely still the song. What only the user's voice has stays.
  private mutating func softened(_ rest: [Float]) -> [Float] {
    let (hop, size) = (Self.hop, Self.size)
    recent.removeFirst(hop)
    recent += rest
    let (re, im) = forward.transform(
      real: vDSP.multiply(recent, Self.window), imaginary: [Float](repeating: 0, count: size))
    var (newRe, newIm) = (Array(re.prefix(Self.bins)), Array(im.prefix(Self.bins)))
    let caution = talking == 0 ? Self.caution.alone : isLowered ? 0.3 : Self.caution.talking
    var range = 0
    for bin in 0..<Self.bins {
      while range < Self.ranges.count - 1, bin >= Self.ranges[range].upperBound { range += 1 }
      let played = pastRe[head][bin] * pastRe[head][bin] + pastIm[head][bin] * pastIm[head][bin]
      trail[bin] = max(played, trail[bin] * 0.78)
      let now = newRe[bin] * newRe[bin] + newIm[bin] * newIm[bin]
      let song = trail[bin] * leak[range]
      let wanted = now > 1e-9 ? max(Self.floor, 1 - caution * song / now) : 1
      // Down slowly and up at once would swallow beginnings; the other way round it warbles. So in between.
      gains[bin] = 0.4 * gains[bin] + 0.6 * wanted
      newRe[bin] *= gains[bin]
      newIm[bin] *= gains[bin]
    }
    let sound = vDSP.multiply(inverse(newRe, newIm), Self.window)
    let ready = vDSP.add(overlap, Array(sound.prefix(hop)))
    overlap = Array(sound.suffix(hop))
    return ready
  }

  private func inverse(_ re: [Float], _ im: [Float]) -> [Float] {
    let size = Self.size
    var (allRe, allIm) = ([Float](repeating: 0, count: size), [Float](repeating: 0, count: size))
    for bin in 0..<Self.bins {
      allRe[bin] = re[bin]
      allIm[bin] = im[bin]
      if bin > 0, bin < size / 2 {
        allRe[size - bin] = re[bin]
        allIm[size - bin] = -im[bin]
      }
    }
    return vDSP.multiply(1 / Float(size), backward.transform(real: allRe, imaginary: allIm).real)
  }

  /// Returns whether somebody else is to be heard, or nil when nothing plays.
  private mutating func learn(from rest: [Float], _ power: [Float]) -> Bool? {
    let (hop, bins) = (Self.hop, Self.bins)
    let (errorRe, errorIm) = forward.transform(
      real: [Float](repeating: 0, count: hop) + rest,
      imaginary: [Float](repeating: 0, count: Self.size))
    var weight = [Float](repeating: 0, count: bins)
    for bin in 0..<bins {
      let error = errorRe[bin] * errorRe[bin] + errorIm[bin] * errorIm[bin]
      noise[bin] = 0.8 * noise[bin] + 0.2 * error
      weight[bin] = 1 / (0.5 * power[bin] + noise[bin] + 1e-6)
    }
    let keep = Self.memory * Self.memory
    for part in 0..<Self.partitions {
      let past = (head + part) % Self.partitions
      for bin in 0..<bins {
        let (a, b) = (pastRe[past][bin], pastIm[past][bin])
        let gain = doubt[part][bin] * weight[bin]
        // The conjugate of what was played, times what's left.
        filterRe[part][bin] += gain * (a * errorRe[bin] + b * errorIm[bin])
        filterIm[part][bin] += gain * (a * errorIm[bin] - b * errorRe[bin])
        let size =
          filterRe[part][bin] * filterRe[part][bin] + filterIm[part][bin] * filterIm[part][bin]
        doubt[part][bin] =
          keep * max(0, 1 - 0.5 * gain * (a * a + b * b)) * doubt[part][bin] + (1 - keep) * size
      }
    }
    // Each part is made a real, causal filter again. Skipping some of them lets the filter overshoot now and then.
    for part in 0..<Self.partitions where part % Self.turns == turn {
      var shape = inverse(filterRe[part], filterIm[part])
      for index in hop..<Self.size { shape[index] = 0 }
      let (re, im) = forward.transform(
        real: shape, imaginary: [Float](repeating: 0, count: Self.size))
      filterRe[part] = Array(re.prefix(bins))
      filterIm[part] = Array(im.prefix(bins))
    }
    turn = (turn + 1) % Self.turns
    return isOther(errorRe, errorIm)
  }

  private mutating func isOther(_ errorRe: [Float], _ errorIm: [Float]) -> Bool? {
    var (isPlaying, over) = (false, 0)
    var now = [Float](repeating: 0, count: Self.ranges.count)
    var isLoud = [Bool](repeating: false, count: Self.ranges.count)
    for (index, range) in Self.ranges.enumerated() {
      var (rest, played) = (Float(0), Float(0))
      for bin in range {
        rest += errorRe[bin] * errorRe[bin] + errorIm[bin] * errorIm[bin]
        played += pastRe[head][bin] * pastRe[head][bin] + pastIm[head][bin] * pastIm[head][bin]
      }
      let width = Float(range.count)
      // About 40 dB in a third of a second, so an echo that's on its way still counts.
      ringing[index] = max(played / width, ringing[index] * 0.78)
      left[index] = 0.6 * left[index] + 0.4 * rest / width
      guard ringing[index] > 1e-4 else { continue }
      isPlaying = true
      now[index] = 10 * log10(max(left[index], 1e-9) / ringing[index])
      isLoud[index] = left[index] > 2e-3
      if isLoud[index], now[index] > usual[index] + max(6, 2 * spread[index]) { over += 1 }
    }
    guard isPlaying else {
      evidence *= 0.88
      return framesOfEcho == 0 || talking > 0 ? nil : false
    }
    framesOfEcho += 1
    let isNew = framesOfEcho < Self.schooling
    // A voice is more than the echo for a while. A new note is so only for a moment.
    evidence = isNew ? 0 : 0.88 * evidence + (1 - 0.88) * min(1, Float(over) / 4)
    lately.removeFirst()
    lately.append(evidence)
    // Only what's surely the echo teaches what an echo is like.
    do {
      // While somebody talks, nearly nothing. Without that little, a louder song would count as a voice for good.
      let isSure = talking == 0 && evidence < 0.2
      let speed: Float = isNew ? 0.08 : isSure ? 0.015 : 0.0025
      for index in Self.ranges.indices where ringing[index] > 1e-4 {
        let distance = now[index] - usual[index]
        usual[index] += speed * distance
        spread[index] += speed * (abs(distance) - spread[index])
        leak[index] = pow(10, usual[index] / 10)
      }
    }
    // Until then everything passes: better a word of the song too many than the user's too few.
    return isNew ? nil : evidence > 0.4
  }
}

extension vDSP {
  fileprivate static func meanSquare(_ values: [Float]) -> Float {
    var result: Float = 0
    vDSP_measqv(values, 1, &result, vDSP_Length(values.count))
    return result
  }
}
