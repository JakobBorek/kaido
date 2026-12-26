import Foundation
import WingsuitCore

/// Speaks to agent-bridge the way a coding agent does: one JSON message per line, over the standard input and output of its server.
actor BridgeLink {
  private let process = Process()
  private let input = Pipe()
  private var waiting: [Int: CheckedContinuation<JSONValue, any Error>] = [:]
  private var count = 0
  private var isOpen = false
  private var reader: Task<Void, Never>?

  /// Same place, same name: what the others wrote while the app was closed is still there.
  init(node: String, server: String, home: URL, toolbox: Toolbox) {
    process.executableURL = URL(filePath: node)
    process.arguments = [server, "--agent=claude"]
    process.currentDirectoryURL = home
    process.environment = toolbox.environment.merging(["AGENT_BRIDGE_NAME": "kaido"]) { $1 }
  }

  func open() async throws {
    let output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    let (chunks, sink) = AsyncStream<Data>.makeStream()
    output.fileHandleForReading.readabilityHandler = { handle in
      let data = handle.availableData
      if data.isEmpty {
        handle.readabilityHandler = nil
        sink.finish()
      } else {
        sink.yield(data)
      }
    }
    try process.run()
    isOpen = true
    reader = Task { [weak self] in
      var rest = Data()
      for await chunk in chunks {
        rest.append(chunk)
        while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
          await self?.receive(Data(rest[rest.startIndex..<end]))
          rest = Data(rest[rest.index(after: end)...])
        }
      }
      await self?.close()
    }
    _ = try await request(
      "initialize",
      [
        "protocolVersion": "2025-06-18", "capabilities": .object([:]),
        "clientInfo": .object(["name": "kaido", "version": "1"]),
      ], limit: .seconds(20))
    try write(["jsonrpc": "2.0", "method": "notifications/initialized"])
  }

  func close() {
    isOpen = false
    reader?.cancel()
    if process.isRunning { process.terminate() }
    for one in waiting.values {
      one.resume(throwing: CrewError.unreachable)
    }
    waiting = [:]
  }

  /// What the tool answers, as text.
  func call(
    _ tool: String, _ arguments: [String: JSONValue] = [:], limit: Duration = .seconds(60)
  ) async throws -> String {
    let answer = try await request(
      "tools/call", ["name": .string(tool), "arguments": .object(arguments)], limit: limit)
    let text = (answer["content"]?.arrayValue ?? []).compactMap { $0["text"]?.stringValue }
      .joined(separator: "\n")
    if answer["isError"]?.boolValue == true { throw CrewError.refused(text) }
    return text
  }

  private func request(
    _ method: String, _ parameters: [String: JSONValue], limit: Duration
  ) async throws -> JSONValue {
    guard isOpen else { throw CrewError.unreachable }
    count += 1
    let id = count
    let patience = Task { [weak self] in
      try await Task.sleep(for: limit)
      await self?.giveUp(id)
    }
    defer { patience.cancel() }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        waiting[id] = continuation
        do {
          try write([
            "jsonrpc": "2.0", "id": .int(id), "method": .string(method),
            "params": .object(parameters),
          ])
        } catch {
          waiting.removeValue(forKey: id)?.resume(throwing: CrewError.unreachable)
        }
      }
    } onCancel: {
      Task { await self.giveUp(id) }
    }
  }

  private func giveUp(_ id: Int) {
    waiting.removeValue(forKey: id)?.resume(throwing: CrewError.unreachable)
  }

  private func write(_ message: [String: JSONValue]) throws {
    var line = JSONValue.object(message).serialized()
    line.append(UInt8(ascii: "\n"))
    try input.fileHandleForWriting.write(contentsOf: line)
  }

  private func receive(_ line: Data) {
    guard let message = try? JSONValue(parsing: line), let id = message["id"]?.intValue,
      let one = waiting.removeValue(forKey: id)
    else { return }
    if let result = message["result"] {
      one.resume(returning: result)
    } else {
      one.resume(throwing: CrewError.refused(message["error"]?["message"]?.stringValue ?? "Error"))
    }
  }
}
