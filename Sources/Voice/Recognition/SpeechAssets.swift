import CryptoKit
import Foundation
import WingsuitCore

/// Fixed content and revisions. Only the v3 split frontend, int8 encoder, joint,
/// vocabulary and unified Silero graph are needed. No optional model discovery.
struct SpeechFile: Sendable {
  let name: String
  let size: Int
  let hash: String
  init(_ name: String, _ size: Int, _ hash: String) {
    self.name = name
    self.size = size
    self.hash = hash
  }

  var url: URL {
    let root = URL(string: "https://huggingface.co/FluidInference/")!
    let revision =
      name.hasPrefix("CamPlus")
      ? "campplus-coreml/resolve/f316edbc70d9023a94aaf8965538aba4330dc28e"
      : name.hasPrefix("silero-")
        ? "silero-vad-coreml/resolve/b419383c55c110e2c9271fa6ee0ea83d03c70d96"
        : "parakeet-tdt-0.6b-v3-coreml/resolve/7dd20fe6b1797d35f5e3307e8b1732d9a178edfe"
    return root.appending(path: revision).appending(path: name)
  }

  /// Tells voices apart. CAM++ by the FunASR and 3D-Speaker projects, converted by Fluid Inference.
  static let voices: [SpeechFile] = [
    SpeechFile(
      "CamPlusPlus_v2.mlmodelc/analytics/coremldata.bin", 243,
      "d0c5e0bf34974549ebc42431a49122d5cc05222a750a864ae53b9d9f625e0d5a"),
    SpeechFile(
      "CamPlusPlus_v2.mlmodelc/coremldata.bin", 411,
      "6412f16c728165dfbefce470359665ab94e3c0b7784d25febdd58faed035edab"),
    SpeechFile(
      "CamPlusPlus_v2.mlmodelc/metadata.json", 2325,
      "5378d1a66538cd6be3ca20400667c2dfdf01911f3c71aa21ef95a34633a1276c"),
    SpeechFile(
      "CamPlusPlus_v2.mlmodelc/model.mil", 833242,
      "6f0506e4e7f01a0f8cf68bb9ba5f02f75ed2184b7d79c4264db3b1a734cb0e2a"),
    SpeechFile(
      "CamPlusPlus_v2.mlmodelc/weights/weight.bin", 27670272,
      "3e5bafbc3d3faa94aff8c72afd22ffae97ce31d87ce70c000585e055cd776c18"),
    SpeechFile(
      "CamPlusPreprocessor_v2.mlmodelc/analytics/coremldata.bin", 243,
      "79a870e41d4cb1681d8a6d971f6df7958c06b7532ff5dfe7a6d554a5c18a775d"),
    SpeechFile(
      "CamPlusPreprocessor_v2.mlmodelc/coremldata.bin", 384,
      "a455197a14ef8f53a4ef8bc10a0b255660c124618b0c256b8b158896c3bb0e3d"),
    SpeechFile(
      "CamPlusPreprocessor_v2.mlmodelc/metadata.json", 1902,
      "b429e84df33fc4f5e6c621144b6c9a478130c1dafa8b289d8e3b2e519eecaeb9"),
    SpeechFile(
      "CamPlusPreprocessor_v2.mlmodelc/model.mil", 5101,
      "5361a74b04fc56879ed8cc46dba654658d5b6e409b789c862e4edd5e223d453a"),
    SpeechFile(
      "CamPlusPreprocessor_v2.mlmodelc/weights/weight.bin", 904832,
      "24c77ee75e17819622b3a69eeaccd57c6f6f05b0f5747c807a6540f032d3f1fb"),
  ]

  // Fluid Inference Core ML conversions, unmodified. Parakeet TDT 0.6B v3 (NVIDIA,
  // CC BY 4.0, https://creativecommons.org/licenses/by/4.0/) and Silero VAD (MIT).
  static let manifest: [SpeechFile] = [
    SpeechFile(
      "Decoder.mlmodelc/analytics/coremldata.bin", 243,
      "4238c4e81ecd0dc94bd7dfbb60f7e2cc824107c1ffe0387b8607b72833dba350"),
    SpeechFile(
      "Decoder.mlmodelc/coremldata.bin", 554,
      "18647af085d87bd8f3121c8a9b4d4564c1ede038dab63d295b4e745cf2d7fb99"),
    SpeechFile(
      "Decoder.mlmodelc/metadata.json", 3427,
      "a39e93cd8371b8ded92635c7804fcd0590f0d1dd9415c6d19a0484be073077d9"),
    SpeechFile(
      "Decoder.mlmodelc/model.mil", 13110,
      "ef2a0a281695398a62fde86ac269c68f73d5b578d7ed3b31f2ba91a2d1ea1f35"),
    SpeechFile(
      "Decoder.mlmodelc/weights/weight.bin", 23604992,
      "48adf0f0d47c406c8253d4f7fef967436a39da14f5a65e66d5a4b407be355d41"),
    SpeechFile(
      "Encoder_v2.mlmodelc/analytics/coremldata.bin", 243,
      "af98d71151609799efbbffc00112fcba4bd91adf0b01135a982c574e91822f9c"),
    SpeechFile(
      "Encoder_v2.mlmodelc/coremldata.bin", 478,
      "70628bd4fd25fb554cc0cebc31356723930c885480132bf3ecd1b5dbe71dd0a2"),
    SpeechFile(
      "Encoder_v2.mlmodelc/model.mil", 1002653,
      "abc621390840dd064e6833dc098101706621e47e17119ead904f8c383211dd1d"),
    SpeechFile(
      "Encoder_v2.mlmodelc/weights/weight.bin", 594211328,
      "8d2c79e15a4545e08fe3a21fe741e42b8bf24329db81de8fdfacd92388ea5a66"),
    SpeechFile(
      "JointDecisionv3.mlmodelc/analytics/coremldata.bin", 243,
      "26def4bf73dd56d29dee21c8ef97cb8969e62f6120ed1adc91e46828e2737b6c"),
    SpeechFile(
      "JointDecisionv3.mlmodelc/coremldata.bin", 521,
      "f5fc08b741400f0088492c9e839418b1e18522f19cba28d361dd030c5f398342"),
    SpeechFile(
      "JointDecisionv3.mlmodelc/metadata.json", 3453,
      "d9307211b9a37e0f0ac260c7660b1571a3de25841035cfdf9b58fd40425f890f"),
    SpeechFile(
      "JointDecisionv3.mlmodelc/model.mil", 11775,
      "be60732943389a047175111a83f8839f3eb39d4803adafa828a0871b2f39818d"),
    SpeechFile(
      "JointDecisionv3.mlmodelc/weights/weight.bin", 12642764,
      "4e0e63d840032f7f07ddb1d64446051166281e5491bf22da8a945c41f6eedb3e"),
    SpeechFile(
      "Preprocessor.mlmodelc/analytics/coremldata.bin", 243,
      "c9beeb989c8d66f8be11df59bc6df277ec76cee404f6865b46243835ef562f6d"),
    SpeechFile(
      "Preprocessor.mlmodelc/coremldata.bin", 486,
      "dbde3f2300842c1fd51ef3ff948a0bcffe65ffd2dca10707f2509f32c1d65b1d"),
    SpeechFile(
      "Preprocessor.mlmodelc/metadata.json", 2841,
      "2a98699e22d279dd37fa1d238aeb1c6db1df0d6fad687775324157689d8f3acf"),
    SpeechFile(
      "Preprocessor.mlmodelc/model.mil", 28181,
      "4b8518a956450fec57f06c2a21bdffc26973f7f1fa6842fb38fe917f896b6b93"),
    SpeechFile(
      "Preprocessor.mlmodelc/weights/weight.bin", 491072,
      "129b76e3aeafa8afa3ea76d995b964b145fe83700d579f6ff42c4c38fa0968ea"),
    SpeechFile(
      "parakeet_vocab.json", 151122,
      "7ec60e05f1b24480736ec0eed40900f4626bce1fa9a60fd700ec7e2a59198735"),
    SpeechFile(
      "silero-vad-unified-256ms-v6.2.1.mlmodelc/analytics/coremldata.bin", 243,
      "8067594eb3126ab8318af507f0c00cabfed40d5fedb8a0ee5075dd02e903d909"),
    SpeechFile(
      "silero-vad-unified-256ms-v6.2.1.mlmodelc/coremldata.bin", 625,
      "7db35a4fd995222a7fb0129713473b15d1462572ab4a2e5e4d56bcaad9e40f41"),
    SpeechFile(
      "silero-vad-unified-256ms-v6.2.1.mlmodelc/metadata.json", 3335,
      "2740be542c611e1ba358e1849b4e265c65cdf0b17192767e1e5de86a31ac94d6"),
    SpeechFile(
      "silero-vad-unified-256ms-v6.2.1.mlmodelc/model.mil", 176918,
      "c6a9d1bf22d413265da0a07a1d14151c3ea2fad296b3aa5859275b33ef1c3270"),
    SpeechFile(
      "silero-vad-unified-256ms-v6.2.1.mlmodelc/weights/weight.bin", 882304,
      "53ecc8b5081146140ab654c89109cf001f2183abddd7a2411c5081feeffff063"),
  ]
}

struct SpeechAssets: Sendable {
  let folder: URL
  let files: [SpeechFile]
  typealias Download = @Sendable (URLRequest) async throws -> (URL, URLResponse)
  private let download: Download

  init(
    folder: URL, files: [SpeechFile] = SpeechFile.manifest,
    download: Download? = nil
  ) {
    self.folder = folder
    self.files = files
    let session = URLSession(configuration: .ephemeral)
    self.download = download ?? { try await session.download(for: $0) }
  }

  static let vad = "silero-vad-unified-256ms-v6.2.1.mlmodelc"
  private let corrupt = VoiceError.engineFailed("The speech files failed verification.")

  private func checkLocation(_ url: URL) throws {
    var part = url
    while part.pathComponents.count >= folder.pathComponents.count {
      if (try? FileManager.default.destinationOfSymbolicLink(atPath: part.path)) != nil {
        throw corrupt
      }
      part.deleteLastPathComponent()
    }
  }

  private func length(_ url: URL) -> Int {
    // URL resource values can cache the old size across appending to a partial file.
    let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes?[.size] as? NSNumber)?.intValue ?? 0
  }

  private func verified(_ url: URL, _ file: SpeechFile) throws -> Bool {
    try checkLocation(url)
    guard length(url) == file.size else { return false }
    let input = try FileHandle(forReadingFrom: url)
    defer { try? input.close() }
    var digest = SHA256()
    while let data = try input.read(upToCount: 1024 * 1024), !data.isEmpty {
      try Task.checkCancellation()
      digest.update(data: data)
    }
    return digest.finalize().map { String(format: "%02x", $0) }.joined() == file.hash
  }

  func installed() throws -> Bool {
    for file in files {
      guard try verified(folder.appending(path: file.name), file) else { return false }
    }
    return true
  }

  func install(progress: @escaping @Sendable (Double) -> Void) async throws {
    let fm = FileManager.default
    let total = files.reduce(0) { $0 + $1.size }
    var count = 0
    progress(0)
    try checkLocation(folder)
    try fm.createDirectory(
      at: folder, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    let volume = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    let remaining = files.reduce(0) {
      $0 + max(0, $1.size - length(folder.appending(path: $1.name)))
    }
    if remaining > 0, let available = volume.volumeAvailableCapacityForImportantUsage,
      available < 2_000_000_000 + remaining
    {
      throw VoiceError.engineFailed("Free up space to install speech recognition.")
    }
    for file in files {
      try Task.checkCancellation()
      let target = folder.appending(path: file.name)
      if try !verified(target, file) {
        try fm.createDirectory(
          at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let part = target.appendingPathExtension("part")
        try checkLocation(part)
        if length(part) > file.size { try fm.removeItem(at: part) }
        if !fm.fileExists(atPath: part.path) { _ = fm.createFile(atPath: part.path, contents: nil) }
        let handle = try FileHandle(forWritingTo: part)
        defer { try? handle.close() }
        var offset = Int(try handle.seekToEnd())
        while offset < file.size {
          try Task.checkCancellation()
          let last = min(offset + 16 * 1024 * 1024, file.size) - 1
          var request = URLRequest(url: file.url)
          request.setValue("bytes=\(offset)-\(last)", forHTTPHeaderField: "Range")
          let (partURL, result) = try await download(request)
          defer { try? fm.removeItem(at: partURL) }
          guard let response = result as? HTTPURLResponse else { throw corrupt }
          if response.statusCode == 200, length(partURL) == file.size {
            try handle.truncate(atOffset: 0)
            offset = 0
          } else if response.statusCode != 206 || length(partURL) != last - offset + 1
            || response.value(forHTTPHeaderField: "Content-Range")
              != "bytes \(offset)-\(last)/\(file.size)"
          {
            throw VoiceError.engineFailed("Speech download interrupted. Try again to resume.")
          }
          let input = try FileHandle(forReadingFrom: partURL)
          defer { try? input.close() }
          while let bytes = try input.read(upToCount: 1024 * 1024), !bytes.isEmpty {
            try Task.checkCancellation()
            try handle.write(contentsOf: bytes)
            offset += bytes.count
            progress(min(0.999, Double(count + offset) / Double(total)))
          }
        }
        try handle.close()
        guard try verified(part, file) else {
          try fm.removeItem(at: part)
          throw corrupt
        }
        if fm.fileExists(atPath: target.path) {
          _ = try fm.replaceItemAt(target, withItemAt: part)
        } else {
          try fm.moveItem(at: part, to: target)
        }
      }
      count += file.size
      progress(Double(count) / Double(total))
    }
  }
}
