import CoreGraphics
import Foundation
import ImageIO
import Testing
import WingsuitCore

@testable import LocalProvider

/// The real runtime and a real model, on pictures drawn by research/grounding/generate.py. Needs
/// WINGSUIT_LOCAL_MODEL (an ID from config/models.lock) and WINGSUIT_LOCAL_FILES (where its files are).
private let environment = ProcessInfo.processInfo.environment

@Suite(
  .serialized, .timeLimit(.minutes(5)),
  .enabled(if: environment["WINGSUIT_LOCAL_MODEL"] != nil, "needs a downloaded model"))
struct LiveModelTests {
  private static let root = URL(filePath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

  private struct Pictures: Decodable {
    struct Scene: Decodable {
      struct Target: Decodable {
        var prompt: String
        var box: [Double]
      }
      var file: String
      var targets: [Target]
    }
    var size: [Int]
    var scenes: [Scene]
  }

  private func picture(_ url: URL, _ size: PixelSize) throws -> EncodedImage {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let data = NSMutableData()
    let target = try #require(
      CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
    CGImageDestinationAddImage(
      target, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    #expect(CGImageDestinationFinalize(target))
    return EncodedImage(
      data: data as Data, format: .jpeg,
      geometry: FrameGeometry(
        displayID: 1,
        region: ScreenRect(x: 0, y: 0, width: Double(size.width), height: Double(size.height)),
        imageSize: size), frameSequence: 1, capturedAt: .now())
  }

  @Test func clicksWhatItWasToldTo() async throws {
    let lock = try JSONDecoder().decode(
      ModelsLock.self, from: Data(contentsOf: Self.root.appending(path: "config/models.lock")))
    let model = try #require(lock.model(id: environment["WINGSUIT_LOCAL_MODEL"]))
    let folder = URL(filePath: try #require(environment["WINGSUIT_LOCAL_FILES"]))
    let pictures = Self.root.appending(path: "build/grounding")
    let list = try JSONDecoder().decode(
      Pictures.self, from: Data(contentsOf: pictures.appending(path: "targets.json")))
    let runtime = LlamaServerRuntime(
      binary: Self.root.appending(path: "research/llama/build/bin/llama-server"))
    let provider = LocalModelProvider(runtime: runtime, model: model, folder: folder)
    var start = ContinuousClock.now
    try await provider.warmUp()
    print("Local \(model.id) loaded and warm in \(ContinuousClock.now - start)")
    let size = PixelSize(width: list.size[0], height: list.size[1])
    var hits = 0
    let targets = list.scenes.prefix(5).flatMap { scene in scene.targets.map { (scene.file, $0) } }
    for (file, target) in targets {
      var conversation = Conversation()
      conversation.append(
        UserTurn(content: [
          .instruction(target.prompt),
          .image(try picture(pictures.appending(path: file), size), note: nil),
        ]))
      start = .now
      var turn: AssistantTurn?
      var usage: TokenUsage?
      for try await event in provider.stream(
        ModelRequest(
          taskID: TaskID(), turn: 1, system: SystemPrompt(base: ""), conversation: conversation))
      {
        if case .finished(let last) = event { turn = last }
        if case .usage(let value) = event { usage = value }
      }
      let time = ContinuousClock.now - start
      var isHit = false
      if case .success(.computer(.leftClick(let at?, _)))? = turn?.toolCalls.first?.action {
        let box = target.box
        isHit = (box[0]...box[2]).contains(at.x) && (box[1]...box[3]).contains(at.y)
      }
      hits += isHit ? 1 : 0
      print(
        "Local \(isHit ? "HIT " : "MISS") \(file) \(target.prompt) \(time) read \(usage?.input ?? 0)"
          + " kept \(usage?.cacheRead ?? 0) wrote \(usage?.output ?? 0) \(turn?.toolCalls.first?.inputText ?? turn?.text ?? "")"
      )
    }
    print(
      "Local \(model.id) hits \(hits)/\(targets.count) memory \(await runtime.residentMegabytes() ?? 0) MB"
    )
    #expect(hits * 10 >= targets.count * 8)
    await runtime.unload()
  }
}
