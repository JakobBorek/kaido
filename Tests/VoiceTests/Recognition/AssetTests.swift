import Foundation
import Testing
import WingsuitCore
@testable import Voice

@Test func verifyAllSpeechAssets() throws {
  let spec = SpeechFile(
    "weights", 3,
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  let folder = AppPaths.models.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let assets = SpeechAssets(folder: folder, files: [spec])
  #expect(try !assets.installed())
  try Data("abc".utf8).write(to: folder.appending(path: "weights"))
  #expect(try assets.installed())
  try Data("abd".utf8).write(to: folder.appending(path: "weights"))
  #expect(try !assets.installed())
  #expect(Set(SpeechFile.manifest.map(\.name)).count == 25)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["WINGSUIT_INSTALL_SPEECH"] == "1"))
func installSpeechAssets() async throws {
  let assets = SpeechAssets(folder: AppPaths.models.appending(path: "parakeet-v3"))
  try await assets.install { fraction in
    if fraction == 1 { print("Voice model verified") }
  }
  #expect(try assets.installed())
}

@Test(arguments: [200, 206, 416])
func resumeSpeechDownload(status: Int) async throws {
  let spec = SpeechFile(
    "weights", 3,
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  let folder = AppPaths.models.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let partial = folder.appending(path: "weights.part")
  try Data("ab".utf8).write(to: partial)
  let assets = SpeechAssets(folder: folder, files: [spec]) { request in
    #expect(request.value(forHTTPHeaderField: "Range") == "bytes=2-2")
    let response = try #require(
      HTTPURLResponse(
        url: spec.url, statusCode: status,
        httpVersion: nil, headerFields: ["Content-Range": "bytes 2-2/3"]))
    let download = folder.appending(path: "received")
    try Data((status == 200 ? "abc" : "c").utf8).write(to: download)
    return (download, response)
  }
  if status == 416 {
    await #expect(throws: VoiceError.self) { try await assets.install { _ in } }
    #expect(try Data(contentsOf: partial) == Data("ab".utf8))
  } else {
    try await assets.install { _ in }
    #expect(try assets.installed())
    #expect(!FileManager.default.fileExists(atPath: partial.path))
  }
}

@Test func refuseSymlinkInModelFolder() async throws {
  let spec = SpeechFile("weights", 3, "bad")
  let folder = AppPaths.models.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let target = folder.appending(path: "test")
  try Data([1]).write(to: target)
  try FileManager.default.createSymbolicLink(
    at: folder.appending(path: "weights.part"),
    withDestinationURL: target)
  let assets = SpeechAssets(folder: folder, files: [spec]) { _ in
    Issue.record("Unexpected download")
    throw CancellationError()
  }
  await #expect(throws: VoiceError.self) { try await assets.install { _ in } }
  #expect(try Data(contentsOf: target) == Data([1]))
}

@Test(arguments: ["bad range", "short body", "bad hash"])
func invalidResumeCannotReplaceModel(fault: String) async throws {
  let spec = SpeechFile(
    "weights", 3, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  let folder = AppPaths.models.appending(path: UUID().uuidString)
  let fm = FileManager.default
  try fm.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: folder) }
  let target = folder.appending(path: spec.name)
  let partial = target.appendingPathExtension("part")
  try Data("old".utf8).write(to: target)
  try Data("a".utf8).write(to: partial)
  let assets = SpeechAssets(folder: folder, files: [spec]) { request in
    #expect(request.value(forHTTPHeaderField: "Range") == "bytes=1-2")
    let response = try #require(
      HTTPURLResponse(
        url: spec.url, statusCode: 206, httpVersion: nil,
        headerFields: ["Content-Range": fault == "bad range" ? "bytes 0-1/3" : "bytes 1-2/3"]))
    let file = folder.appending(path: "received")
    try Data((fault == "short body" ? "b" : "bd").utf8).write(to: file)
    return (file, response)
  }
  await #expect(throws: VoiceError.self) { try await assets.install { _ in } }
  #expect(try Data(contentsOf: target) == Data("old".utf8))
  if fault == "bad hash" {
    #expect(!fm.fileExists(atPath: partial.path))
  } else {
    #expect(try Data(contentsOf: partial) == Data("a".utf8))
  }
}
