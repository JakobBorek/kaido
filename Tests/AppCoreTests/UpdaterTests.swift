import CryptoKit
import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import AppCore

/// Answers downloads from memory.
private final class Shelf: URLProtocol, @unchecked Sendable {
  static let files = Locked<[String: Data]>([:])
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let data = Self.files.value[request.url!.lastPathComponent]
    let response = HTTPURLResponse(
      url: request.url!, statusCode: data == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    if let data { client?.urlProtocol(self, didLoad: data) }
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

@Suite(.serialized) struct UpdaterTests {
  private let home = FileManager.default.temporaryDirectory.appending(path: "updater-\(UUID())")
  private var app: URL { home.appending(path: "Applications/Kaido.app") }

  @discardableResult
  private func run(_ tool: String, _ arguments: [String]) throws -> Int32 {
    let process = Process()
    process.executableURL = URL(filePath: tool)
    process.arguments = arguments
    process.standardError = nil
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus
  }

  /// A tiny signed app.
  private func make(_ build: Int, at place: URL, id: String = AppIdentity.bundleID) throws {
    let files = FileManager.default
    let binary = place.appending(path: "Contents/MacOS/Wingsuit")
    try files.createDirectory(
      at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
    try files.copyItem(at: URL(filePath: "/usr/bin/true"), to: binary)
    let info: NSDictionary = [
      "CFBundleIdentifier": id, "CFBundleVersion": "\(build)", "CFBundleExecutable": "Wingsuit",
      "CFBundlePackageType": "APPL",
    ]
    try info.write(to: place.appending(path: "Contents/Info.plist"))
    try #require(try run("/usr/bin/codesign", ["--force", "-s", "-", place.path]) == 0)
  }

  private func publish(_ build: Int, id: String = AppIdentity.bundleID) throws -> Release {
    let place = home.appending(path: "made-\(build)/Kaido.app")
    try make(build, at: place, id: id)
    let archive = home.appending(path: "\(build).zip")
    try run("/usr/bin/ditto", ["-c", "-k", "--keepParent", place.path, archive.path])
    let data = try Data(contentsOf: archive)
    Shelf.files.update { $0["\(build).zip"] = data }
    return Release(
      version: "1.\(build)", build: build, date: "2026-12-24", notes: [],
      url: URL(string: "https://kaido.test/\(build).zip")!, size: data.count,
      sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
      minimumSystem: "26.0")
  }

  /// `quits` stands for the app: the swap waits until it's gone.
  private func updater(_ quits: Process) -> Updater {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [Shelf.self]
    var updater = Updater(
      configuration: configuration, app: app, folder: home.appending(path: "updates"), current: 5,
      quit: { quits.terminate() })
    updater.waitsFor = quits.processIdentifier
    updater.opener = "/usr/bin/true"
    return updater
  }
  private func running() throws -> Process {
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sleep")
    process.arguments = ["60"]
    try process.run()
    return process
  }
  private var installed: String? {
    NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleVersion"]
      as? String
  }
  private func wait(for build: String) async {
    let end = ContinuousClock.now + .seconds(20)
    while installed != build
      || FileManager.default.fileExists(atPath: home.appending(path: "updates").path), .now < end
    { try? await Task.sleep(for: .milliseconds(20)) }
    #expect(installed == build)
  }

  @Test func forwardAndBackAgain() async throws {
    defer { try? FileManager.default.removeItem(at: home) }
    try make(5, at: app)
    let (newer, older) = (try publish(6), try publish(4))
    for release in [newer, older] {
      let process = try running()
      try await updater(process).install(release) { _ in }
      await wait(for: "\(release.build)")
      #expect(!process.isRunning)
      #expect(try run("/usr/bin/codesign", ["--verify", "--strict", app.path]) == 0)
    }
  }

  @Test func whatIsNotGenuineChangesNothing() async throws {
    defer { try? FileManager.default.removeItem(at: home) }
    try make(5, at: app)
    let process = try running()
    defer { process.terminate() }
    // Changed on the way, another app, another version than promised.
    let changed = try publish(7)
    Shelf.files.update { $0["7.zip"]?[100] ^= 1 }
    var mislabeled = try publish(9)
    mislabeled.build = 10
    for release in [changed, try publish(8, id: "com.example.other"), mislabeled] {
      await #expect(throws: UpdateError.notGenuine) {
        try await updater(process).install(release) { _ in }
      }
    }
    // Changed after it was signed.
    let place = home.appending(path: "made-11/Kaido.app")
    let good = try publish(11)
    try Updater.check(place, good)
    try Data("x".utf8).write(to: place.appending(path: "Contents/extra"))
    #expect(throws: UpdateError.notGenuine) { try Updater.check(place, good) }

    var gone = good
    gone.url = URL(string: "https://kaido.test/nothing.zip")!
    await #expect(throws: UpdateError.offline) {
      try await updater(process).install(gone) { _ in }
    }
    #expect(process.isRunning && installed == "5")
  }

  @Test func fromTheDownloadsFolderItSaysWhatToDo() {
    #expect(!Updater.canReplace(URL(filePath: "/private/var/x/AppTranslocation/1/d/Kaido.app")))
    #expect(!Updater.canReplace(URL(filePath: "/usr/bin/swift")))
  }

  /// `KAIDO_LIVE_UPDATE=1 scripts/test.sh --module AppCore --filter liveUpdate`: the published list and download, into
  /// a throwaway folder in place of a tiny older app.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["KAIDO_LIVE_UPDATE"] != nil))
  func liveUpdate() async throws {
    defer { try? FileManager.default.removeItem(at: home) }
    try make(1, at: app)
    let process = try running()
    defer { process.terminate() }
    var updater = Updater(
      app: app, folder: home.appending(path: "updates"), current: 1, quit: { process.terminate() })
    updater.waitsFor = process.processIdentifier
    updater.opener = "/usr/bin/true"
    let releases = try await updater.releases()
    let newest = try #require(releases.first)
    print("published:", releases.map { "\($0.version) (\($0.build))" }.joined(separator: ", "))
    let steps = Locked<[Double]>([])
    try await updater.install(newest) { step in steps.update { $0.append(step) } }
    await wait(for: "\(newest.build)")
    print("installed build", installed ?? "none", "after", steps.value.count, "steps of progress")
    #expect(steps.value.count > 3, "The bar has to move while it loads")
    #expect(try run("/usr/bin/codesign", ["--verify", "--strict", "--deep", app.path]) == 0)
  }
}
