import AppKit
import SwiftUI
import Testing
import WingsuitCore
import WingsuitMocks
@testable import AgentTools

/// Render the hosting view alone, never the display. This works even on a machine without
/// Screen Recording permission. The optional gallery contains only synthetic text.
@MainActor
struct ChatGalleryTests {
  @Test(
    .enabled(
      if: ProcessInfo.processInfo.environment["WINGSUIT_CHAT_GALLERY"] == "1",
      "Set WINGSUIT_CHAT_GALLERY=1 to render chat gallery images under build/chat-gallery."))
  func render() async throws {
    _ = NSApplication.shared
    let output = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appending(path: "build/chat-gallery")
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let date = Date(timeIntervalSince1970: 1_790_000_000)
    let sample = ChatTranscript(
      title: "Packing for the coast",
      messages: [
        .init(role: .user, text: "What should I bring for a day on the coast?", at: date),
        .init(
          role: .assistant,
          text: """
            ## A light day pack

            Bring a **waterproof layer** and enough water for the return walk.

            - Pack the map in a dry pocket.
            - Leave room for a warm layer.

            | Item | Amount |
            | --- | --- |
            | Water | 2 litres |
            | Lunch | 1 portion |
            """, at: date),
      ])
    for dark in [false, true] {
      for state in ["history", "empty", "stream", "compact", "error", "smallest"] {
        let model = ChatModel(
          dependencies: .mock(), agent: MockAgentController(), store: MockChatStore(),
          budgetNotice: { nil })
        model.chats = [
          sample,
          ChatTranscript(
            title: "Garden layout",
            messages: [
              .init(
                role: .user, text: "Which herbs grow together?", at: date.addingTimeInterval(-3600))
            ]),
        ]
        model.selected = state == "empty" ? nil : sample.id
        if state == "stream" {
          model.outgoing = "And if it rains?"
          model.pending = "Keep a **dry pair of socks** in a sealed bag."
        }
        if state == "compact" { model.draft = "What do I need for the trip?" }
        if state == "error" {
          model.draft = "Which route is shorter?"
          model.problem = "Couldn’t get a reply. Check your engine in Settings and try again."
        }
        // The window's minimum size with everything that can grow at once.
        if state == "smallest" {
          model.chats[0].title = "Packing for three days on the coast with a tent and a stove"
          model.draft = Array(repeating: "Which of these can stay at home?", count: 7)
            .joined(separator: "\n")
          model.problem = "Couldn’t get a reply. Check your engine in Settings and try again."
        }
        let size =
          switch state {
          case "compact": CGSize(width: 465, height: 620)
          case "smallest": CGSize(width: 440, height: 360)
          default: CGSize(width: 850, height: 620)
          }
        let root = ChatView(model: model)
          .environment(\.colorScheme, dark ? .dark : .light)
          .frame(width: size.width, height: size.height)
        let host = NSHostingView(rootView: root)
        let window = NSWindow(
          contentRect: CGRect(origin: .zero, size: size),
          styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(160))
        host.displayIfNeeded()
        let bitmap = try #require(
          NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        let name = state + (dark ? "-dark.png" : "-light.png")
        try data.write(to: output.appending(path: name))
        window.contentView = nil
        window.close()
      }
    }
  }
}
