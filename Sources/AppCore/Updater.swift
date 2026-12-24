import AppKit
import Foundation
import Security
import Synchronization
import WingsuitCore

/// Loads other versions of the app and swaps it for them.
public struct Updater: Updating {
  private let session: URLSession
  private let app: URL
  private let folder: URL
  private let quit: @MainActor @Sendable () -> Void
  public let current: Int
  /// Tests wait for another process, and open nothing.
  var waitsFor = getpid()
  var opener = "/usr/bin/open"

  public init(
    configuration: URLSessionConfiguration = .ephemeral, app: URL = Bundle.main.bundleURL,
    folder: URL = AppPaths.home.appending(path: "updates"),
    current: Int = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0,
    quit: @escaping @MainActor @Sendable () -> Void = { NSApplication.shared.terminate(nil) }
  ) {
    // Sends no cookies and keeps nothing.
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.timeoutIntervalForRequest = 20
    session = URLSession(configuration: configuration)
    self.app = app
    self.folder = folder
    self.current = current
    self.quit = quit
  }

  public func releases() async throws -> [Release] {
    let list = UpdateFeed.address
    let signature = list.deletingLastPathComponent()
      .appending(path: list.lastPathComponent + UpdateFeed.signatureSuffix)
    async let data = load(list)
    async let proof = load(signature)
    return try UpdateFeed.read(try await data, signature: try await proof)
  }

  private func load(_ url: URL) async throws(UpdateError) -> Data {
    guard let (data, response) = try? await session.data(from: url),
      (response as? HTTPURLResponse)?.statusCode == 200, data.count < 2_000_000
    else { throw .offline }
    return data
  }

  public func install(
    _ release: Release, progress: @escaping @Sendable (Double) -> Void
  ) async throws {
    guard UpdateFeed.runs(release, on: ProcessInfo.processInfo.operatingSystemVersion) else {
      throw UpdateError.needsNewerSystem(release.minimumSystem)
    }
    guard Self.canReplace(app) else { throw UpdateError.notInApplications }
    let place = folder.appending(path: "\(release.build)", directoryHint: .isDirectory)
    try? FileManager.default.removeItem(at: folder)
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    do {
      let archive = try await download(release, to: place, progress)
      let new = try await unpack(archive, in: place)
      try Self.check(new, release)
      try swap(for: new)
    } catch {
      try? FileManager.default.removeItem(at: folder)
      throw error as? UpdateError ?? .failed
    }
    progress(1)
    await quit()
  }

  private func download(
    _ release: Release, to place: URL, _ progress: @escaping @Sendable (Double) -> Void
  ) async throws -> URL {
    let watcher = DownloadWatcher(size: release.size, progress)
    guard
      let (file, response) = try? await session.download(from: release.url, delegate: watcher),
      (response as? HTTPURLResponse)?.statusCode == 200
    else { throw UpdateError.offline }
    let archive = place.appending(path: "app.zip")
    try FileManager.default.moveItem(at: file, to: archive)
    guard UpdateFeed.isGenuine(try Data(contentsOf: archive), release) else {
      throw UpdateError.notGenuine
    }
    return archive
  }

  private func unpack(_ archive: URL, in place: URL) async throws -> URL {
    let target = place.appending(path: "unpacked", directoryHint: .isDirectory)
    try await Self.run("/usr/bin/ditto", ["-x", "-k", archive.path, target.path])
    let found = try FileManager.default.contentsOfDirectory(
      at: target, includingPropertiesForKeys: nil
    ).filter { $0.pathExtension == "app" }
    guard found.count == 1, let app = found.first else { throw UpdateError.notGenuine }
    return app
  }

  /// It's this app, it's the promised version, and nothing in it was changed after it was signed.
  static func check(_ app: URL, _ release: Release) throws(UpdateError) {
    let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
    guard info?["CFBundleIdentifier"] as? String == AppIdentity.bundleID,
      info?["CFBundleVersion"] as? String == "\(release.build)"
    else { throw .notGenuine }
    var code: SecStaticCode?
    let flags = SecCSFlags(
      rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
    guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
      SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    else { throw .notGenuine }
  }

  /// macOS runs an app from the Downloads folder in a hidden copy that can't be changed.
  static func canReplace(_ app: URL) -> Bool {
    app.pathExtension == "app" && !app.path.contains("/AppTranslocation/")
      && FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path)
  }

  /// Waits until the app has quit, then swaps the two. If that fails, the old one goes back to its place.
  private func swap(for new: URL) throws {
    let old = folder.appending(path: "old.app")
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    // Paths are arguments, never part of the script.
    process.arguments = [
      "-c",
      """
      while kill -0 "$1" 2>/dev/null; do sleep 0.1; done
      if mv "$2" "$4"; then
        mv "$3" "$2" || mv "$4" "$2"
      fi
      "$6" "$2"
      rm -rf "$5"
      """,
      "sh", "\(waitsFor)", app.path, new.path, old.path, folder.path, opener,
    ]
    try process.run()
  }

  private static func run(_ tool: String, _ arguments: [String]) async throws {
    try await withCheckedThrowingContinuation {
      (continuation: CheckedContinuation<Void, any Error>) in
      let process = Process()
      process.executableURL = URL(filePath: tool)
      process.arguments = arguments
      process.standardError = nil
      process.terminationHandler = { process in
        if process.terminationStatus == 0 {
          continuation.resume()
        } else {
          continuation.resume(throwing: UpdateError.failed)
        }
      }
      do { try process.run() } catch { continuation.resume(throwing: error) }
    }
  }
}

/// How far a download is. The system reports it only through the task's own progress when somebody awaits the file.
private final class DownloadWatcher: NSObject, URLSessionTaskDelegate, Sendable {
  private let progress: @Sendable (Double) -> Void
  private let size: Double
  private let observation = Mutex<NSKeyValueObservation?>(nil)

  init(size: Int, _ progress: @escaping @Sendable (Double) -> Void) {
    self.size = Double(max(size, 1))
    self.progress = progress
  }

  func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
    let new = task.observe(\.countOfBytesReceived) { [size, progress] task, _ in
      // The last bit is checking and unpacking.
      progress(min(0.95, Double(task.countOfBytesReceived) / size))
    }
    observation.withLock { $0 = new }
  }
}
