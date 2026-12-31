@preconcurrency import CoreML
import Foundation

/// Hears from the melody whether somebody is through or only thinking. A full stop doesn't tell: the recognizer puts one at every pause
/// that comes after something that could be a sentence.
///
/// Smart Turn v3.2 by Daily (BSD 2-Clause, `Support/Licenses/smart-turn.txt`), 16 MB. A look takes 5 ms and stays on this Mac.
actor TurnSense {
  static let shared = TurnSense(
    Bundle.main.url(forResource: "smart_turn", withExtension: "mlmodelc"))

  private let place: URL?
  private var model: MLModel?
  private var hasTried = false
  /// Eight seconds, the end of the sound at the end.
  private static let length = 128_000

  init(_ place: URL?) { self.place = place }

  /// Loads it, once. The first time on a new macOS that takes a second or two, so it's done ahead.
  func prepare() async {
    guard !hasTried else { return }
    hasTried = true
    guard let place else { return }
    let options = MLModelConfiguration()
    options.computeUnits = .cpuAndNeuralEngine
    // Loading takes its time. It mustn't keep a thread that others are waiting for.
    model = try? await MLModel.load(contentsOf: place, configuration: options)
    _ = finished([Float](repeating: 0.001, count: 16_000))
  }

  /// 0 to 1: how sure it is that they've said what they wanted to say. `sound` ends in the pause. Nil when it isn't there.
  func finished(_ sound: [Float]) -> Float? {
    guard let model, sound.count >= 4800,
      let input = try? MLMultiArray(shape: [1, NSNumber(value: Self.length)], dataType: .float32)
    else { return nil }
    let end = sound.suffix(Self.length)
    input.withUnsafeMutableBufferPointer(ofType: Float.self) { target, _ in
      target.initialize(repeating: 0)
      let start = Self.length - end.count
      for (index, sample) in end.enumerated() { target[start + index] = sample }
    }
    guard let features = try? MLDictionaryFeatureProvider(dictionary: ["audio": input]),
      let answer = try? model.prediction(from: features),
      let value = answer.featureValue(for: "probability")?.multiArrayValue, value.count > 0
    else { return nil }
    let sure = value[0].floatValue
    return sure.isFinite ? min(max(sure, 0), 1) : nil
  }
}
