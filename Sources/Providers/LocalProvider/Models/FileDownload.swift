import CryptoKit
import Foundation
import Synchronization
import WingsuitCore

struct DownloadFailure: Error {
  var message: String
  var isTemporary: Bool
}

/// One file, straight from the network to the disk, with its checksum computed on the way.
///
/// `@unchecked Sendable`: everything mutable is touched only on the session's serial delegate queue,
/// except the continuation, which has a lock.
final class FileDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let file: ModelFile
  private let part: URL
  private var handle: FileHandle?
  private var hasher = SHA256()
  private var received: Int64 = 0
  private var failure: DownloadFailure?
  private var progress: @Sendable (Int64) -> Void = { _ in }
  private let continuation = Mutex<CheckedContinuation<String, any Error>?>(nil)

  init(file: ModelFile, part: URL) {
    self.file = file
    self.part = part
  }

  /// Returns the checksum of the complete file.
  func run(progress: @escaping @Sendable (Int64) -> Void) async throws -> String {
    self.progress = progress
    try await open()
    defer { try? handle?.close() }
    if received == file.bytes { return digest() }
    progress(received)

    var request = URLRequest(url: file.url, cachePolicy: .reloadIgnoringLocalCacheData)
    request.timeoutInterval = 60
    if received > 0 { request.setValue(range, forHTTPHeaderField: "Range") }
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 1
    let settings = URLSessionConfiguration.ephemeral
    settings.waitsForConnectivity = false
    settings.httpAdditionalHeaders = ["Accept-Encoding": "identity"]
    let session = URLSession(configuration: settings, delegate: self, delegateQueue: queue)
    defer { session.invalidateAndCancel() }
    let task = session.dataTask(with: request)
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { next in
        continuation.withLock { $0 = next }
        task.resume()
      }
    } onCancel: {
      task.cancel()
    }
  }

  private var range: String { "bytes=\(received)-" }

  /// Takes up what's there. Only one download at a time may write to it.
  private func open() async throws {
    let flags = O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC
    var descriptor = Darwin.open(part.path, flags, 0o600)
    // Someone who pauses and goes on at once finds the old download still letting go of the file.
    for _ in 0..<60 where descriptor < 0 && errno == EWOULDBLOCK {
      try await Task.sleep(for: .milliseconds(50))
      descriptor = Darwin.open(part.path, flags, 0o600)
    }
    guard descriptor >= 0 else {
      throw DownloadFailure(message: "The file is being downloaded already.", isTemporary: false)
    }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    self.handle = handle
    if Int64(try handle.seekToEnd()) > file.bytes { try handle.truncate(atOffset: 0) }
    try handle.seek(toOffset: 0)
    while let data = try handle.read(upToCount: 4 << 20), !data.isEmpty {
      try Task.checkCancellation()
      hasher.update(data: data)
      received += Int64(data.count)
    }
  }

  private func startOver() throws {
    try handle?.truncate(atOffset: 0)
    try handle?.seek(toOffset: 0)
    hasher = SHA256()
    received = 0
  }

  private func digest() -> String {
    hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  // MARK: URLSessionDataDelegate

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
  ) async -> URLRequest? {
    // The host may hand over to a content server, but never to an unprotected one.
    guard let url = request.url, url.scheme == "https" || url.scheme == file.url.scheme else {
      return nil
    }
    var request = request
    if received > 0 { request.setValue(range, forHTTPHeaderField: "Range") }
    return request
  }

  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse
  ) async -> URLSession.ResponseDisposition {
    guard let response = response as? HTTPURLResponse else { return .cancel }
    switch response.statusCode {
    case 206:
      let given = response.value(forHTTPHeaderField: "Content-Range") ?? ""
      if given.hasPrefix("bytes \(received)-"), given.hasSuffix("/\(file.bytes)") { return .allow }
      failure = DownloadFailure(message: "The server sent the wrong part.", isTemporary: true)
    case 200:
      // Resuming isn't possible here, so this is the whole file again.
      do {
        try startOver()
        return .allow
      } catch {
        failure = DownloadFailure(message: "The file couldn't be written.", isTemporary: false)
      }
    case 408, 429, 500...599:
      failure = DownloadFailure(
        message: "The server answered \(response.statusCode).", isTemporary: true)
    default:
      failure = DownloadFailure(
        message: "The server answered \(response.statusCode).", isTemporary: false)
    }
    return .cancel
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard failure == nil else { return }
    guard received + Int64(data.count) <= file.bytes else {
      failure = DownloadFailure(message: "The file is longer than expected.", isTemporary: false)
      return dataTask.cancel()
    }
    do {
      try handle?.write(contentsOf: data)
    } catch {
      failure = DownloadFailure(
        message: "The disk is full or can't be written.", isTemporary: false)
      return dataTask.cancel()
    }
    hasher.update(data: data)
    received += Int64(data.count)
    progress(received)
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?
  ) {
    let next = continuation.withLock { value in
      defer { value = nil }
      return value
    }
    if let failure {
      next?.resume(throwing: failure)
    } else if let error {
      if (error as? URLError)?.code == .cancelled {
        next?.resume(throwing: CancellationError())
      } else {
        next?.resume(
          throwing: DownloadFailure(message: error.localizedDescription, isTemporary: true))
      }
    } else if received < file.bytes {
      next?.resume(
        throwing: DownloadFailure(message: "The connection ended early.", isTemporary: true))
    } else {
      next?.resume(returning: digest())
    }
  }
}

/// Turns received bytes into a calm progress display: at most ten reports a second, and a speed that
/// doesn't jump.
final class ProgressMeter: Sendable {
  private struct State {
    var received: Int64 = 0
    var reportedAt: ContinuousClock.Instant?
    var measured: (at: ContinuousClock.Instant, bytes: Int64)?
    var speed = 0.0
  }

  private let total: Int64
  private let report: @Sendable (DownloadProgress) -> Void
  private let state = Mutex(State())

  init(total: Int64, report: @escaping @Sendable (DownloadProgress) -> Void) {
    self.total = total
    self.report = report
  }

  func set(_ bytes: Int64) {
    let now = ContinuousClock.now
    let progress = state.withLock { state -> DownloadProgress? in
      state.received = bytes
      if let last = state.measured {
        let passed = now - last.at
        if bytes < last.bytes {
          state.measured = (now, bytes)
        } else if passed >= .milliseconds(500) {
          let speed = Double(bytes - last.bytes) / (passed / .seconds(1))
          state.speed = state.speed == 0 ? speed : state.speed * 0.7 + speed * 0.3
          state.measured = (now, bytes)
        }
      } else {
        state.measured = (now, bytes)
      }
      if let last = state.reportedAt, now - last < .milliseconds(100) { return nil }
      state.reportedAt = now
      return snapshot(.downloading, state)
    }
    if let progress { report(progress) }
  }

  func verify() { report(state.withLock { snapshot(.verifying, $0) }) }

  func finish() {
    report(DownloadProgress(phase: .finished, receivedBytes: total, totalBytes: total))
  }

  private func snapshot(_ phase: DownloadProgress.Phase, _ state: State) -> DownloadProgress {
    DownloadProgress(
      phase: phase, receivedBytes: state.received, totalBytes: total, bytesPerSecond: state.speed)
  }
}
