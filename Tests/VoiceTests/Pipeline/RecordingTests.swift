import Foundation
import Testing
import WingsuitCore

@testable import Voice

@Suite struct RecordingTests {
  @Test func aPieceMayGoOnOnTheNextPage() {
    func page(_ table: [UInt8], _ body: [UInt8]) -> [UInt8] {
      Array("OggS".utf8) + [UInt8](repeating: 0, count: 22) + [UInt8(table.count)] + table + body
    }
    let long = [UInt8](repeating: 7, count: 300)
    let bytes =
      page([3, 255], [1, 2, 3] + long.prefix(255)) + page([45, 2], long.suffix(45) + [8, 9])
    #expect(Recording.packets(in: bytes) == [[1, 2, 3], long, [8, 9]])
    #expect(Recording.packets(in: Array(bytes.dropLast())).count == 2, "cut off in the middle")
    #expect(Recording.packets(in: [1, 2, 3]).isEmpty)
  }

  @Test func eachPacketSaysHowLongItIs() {
    #expect(Recording.frames(in: [0b0100_1000]) == 960, "20 ms")
    #expect(Recording.frames(in: [0b0101_1000]) == 2880, "60 ms, what Telegram sends")
    #expect(Recording.frames(in: [0b1111_1001, 0]) == 1920, "two of them")
    #expect(Recording.frames(in: [0b1111_1011, 3]) == 2880, "three, says the second byte")
    #expect(Recording.frames(in: []) == nil)
  }

  @Test func whatIsNoSoundIsNoSound() {
    #expect(throws: (any Error).self) { try Recording.samples(of: Data("hello".utf8)) }
    #expect(throws: (any Error).self) { try Recording.samples(of: Data("OggS".utf8)) }
  }

  /// WINGSUIT_RECORDINGS is a folder with sound files. Prints what's said in each, with the recognizer from WINGSUIT_HOME.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["WINGSUIT_RECORDINGS"] != nil))
  func voiceMessagesAreUnderstood() async throws {
    let folder = URL(filePath: ProcessInfo.processInfo.environment["WINGSUIT_RECORDINGS"]!)
    let engine = ParakeetEngine()
    try await engine.prepareInstalled()
    for file in try FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: nil
    )
    .sorted(by: { $0.path < $1.path }) {
      let start = ContinuousClock.now
      let samples = try Recording.samples(of: Data(contentsOf: file))
      let words = await engine.words(in: samples) ?? "nothing"
      print(
        "Recording \(file.lastPathComponent): \(samples.count / 16) ms, \(ContinuousClock.now - start): \(words)"
      )
      #expect(!words.isEmpty && words != "nothing")
    }
  }
}
