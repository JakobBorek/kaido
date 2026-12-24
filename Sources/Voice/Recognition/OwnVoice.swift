@preconcurrency import CoreML
import FluidAudio
import Foundation
import WingsuitCore

/// Turns a piece of speech into numbers that are close together for the same person and far apart for
/// different ones. Runs on this Mac. What it hears is never kept.
public actor OwnVoice {
  private let assets: SpeechAssets
  private var embedder: CampPlusEmbedder?

  public init(folder: URL = AppPaths.models.appending(path: "campplus-v2")) {
    assets = SpeechAssets(folder: folder, files: SpeechFile.voices)
  }

  public static let downloadMegabytes = 29

  public var isInstalled: Bool { embedder != nil || (try? assets.installed()) == true }

  public func install(progress: @escaping @Sendable (Double) -> Void) async throws {
    try await assets.install(progress: progress)
    try await prepare()
  }

  /// Never goes online.
  public func prepare() async throws {
    guard embedder == nil else { return }
    guard try assets.installed() else { throw VoiceError.modelNotInstalled }
    let models = try CampPlusModels.load(from: assets.folder)
    let embedder = CampPlusEmbedder(models: models)
    // The first time takes much longer than all the others.
    _ = try await embedder.embed(audio: [Float](repeating: 0.001, count: 24000))
    self.embedder = embedder
  }

  /// At least half a second of speech, 16 kHz.
  func print(of audio: [Float]) async throws -> [Float] {
    guard let embedder else { throw VoiceError.modelNotInstalled }
    return try await embedder.embed(audio: audio)
  }

  /// 1 is the same voice, around 0 a different one.
  static func likeness(_ a: [Float], _ b: [Float]) -> Float {
    guard a.count == b.count else { return 0 }
    return zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
  }

  static func mean(_ prints: [[Float]]) -> [Float] {
    guard let first = prints.first else { return [] }
    var sum = [Float](repeating: 0, count: first.count)
    for print in prints { for index in sum.indices { sum[index] += print[index] } }
    let length = max(sum.reduce(0) { $0 + $1 * $1 }.squareRoot(), 1e-9)
    return sum.map { $0 / length }
  }
}
