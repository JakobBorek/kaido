#if DEBUG
  import AppCore
  import AppKit
  import Synchronization
  import WingsuitCore

  /// The whole app, bar and all, in a home of its own: it's told something as if somebody had typed it, and takes pictures of its own windows meanwhile.
  ///
  ///     open -n --env WINGSUIT_HOME=HOME --env KAIDO_PLACE=PROJECTS Kaido.app --args --bar --pictures FOLDER --end 600 --say "Build me …" "@300 open it"
  /// A phone on paper, for `--phone`: what would be sent there is printed. It never presses a button, so nothing is approved by it.
  final class PaperPhone: PhoneTalking {
    private let written = Broadcaster<String>()
    var isConnected: Bool { true }
    func words() -> AsyncStream<String> { written.subscribe() }
    func listen() async {}
    func write(_ words: String) { written.send(words) }
    func tell(_ news: OwnerNews) async {
      // Only how big it is, and how much of it has changed since the last one. What's on the screen is nobody's business here.
      let image = news.picture.flatMap { NSImage(contentsOfFile: $0) }?
        .cgImage(forProposedRect: nil, context: nil, hints: nil)
      let size = image.map {
        " [with a picture, \($0.width) × \($0.height), \(changed(since: $0)) of it new]"
      }
      print("phone hears: \(news.text)\(size ?? "")")
    }
    private let last = Mutex<[UInt8]>([])
    private func changed(since image: CGImage) -> String {
      let (width, height) = (image.width / 4, image.height / 4)
      var pixels = [UInt8](repeating: 0, count: width * height * 4)
      let context = CGContext(
        data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      let before = last.withLock { last in
        defer { last = pixels }
        return last
      }
      guard before.count == pixels.count else { return "all" }
      var count = 0
      for at in stride(from: 0, to: pixels.count, by: 4) {
        var difference = 0
        for part in 0..<3 { difference += abs(Int(pixels[at + part]) - Int(before[at + part])) }
        if difference > 60 { count += 1 }
      }
      return String(format: "%.3f %%", Double(count) / Double(max(width * height, 1)) * 100)
    }
    func ask(_ question: OwnerQuestion) async -> String? {
      print("phone is asked: \(question.text) \(question.answers)")
      return nil
    }
  }

  @MainActor
  enum TryOut {
    /// `--phone`: the sentences come from there and not from the bar. "voice:FILE" is a voice message.
    static let phone = CommandLine.arguments.contains("--phone") ? PaperPhone() : nil
    static var hear: @Sendable (Data) async -> String? = { _ in nil }

    /// Where projects go while something is tried out, so the user's own folder stays as it is.
    nonisolated static var place: URL? {
      ProcessInfo.processInfo.environment["KAIDO_PLACE"].map { URL(filePath: $0) }
    }

    static func begin(_ coordinator: AppCoordinator) {
      let arguments = CommandLine.arguments
      func value(of flag: String) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
          return nil
        }
        return arguments[index + 1]
      }
      guard let say = arguments.firstIndex(of: "--say") else { return }
      setlinebuf(stdout)
      let start = Date()
      for sentence in arguments[(say + 1)...] {
        let parts = sentence.split(separator: " ", maxSplits: 1)
        let wait = parts.first?.hasPrefix("@") == true ? Double(parts[0].dropFirst()) : nil
        let words = wait == nil ? sentence : String(parts.last ?? "")
        Task {
          try? await Task.sleep(for: .seconds(wait ?? 6))
          print("\(Int(-start.timeIntervalSinceNow))s said: \(words)")
          guard let phone else { return coordinator.submit(words) }
          guard words.hasPrefix("voice:") else { return phone.write(words) }
          let sound = try? Data(contentsOf: URL(filePath: String(words.dropFirst(6))))
          let understood = await sound.asyncMap(hear) ?? nil
          print("understood: \(understood ?? "nothing")")
          if let understood { phone.write(understood) }
        }
      }
      if let folder = value(of: "--pictures") {
        Task { await photograph(into: URL(filePath: folder), since: start) }
      }
      Task {
        try? await Task.sleep(for: .seconds(value(of: "--end").flatMap(Double.init) ?? 60))
        NSApp.terminate(nil)
      }
    }

    /// Only its own windows, drawn by themselves. The screen isn't looked at.
    private static func photograph(into folder: URL, since start: Date) async {
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      var last: [Int: Data] = [:]
      while !Task.isCancelled {
        for window in NSApp.windows where window.isVisible && window.frame.width > 60 {
          guard let view = window.contentView?.superview ?? window.contentView,
            let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds)
          else { continue }
          view.cacheDisplay(in: view.bounds, to: picture)
          guard let data = picture.representation(using: .png, properties: [:]),
            last[window.windowNumber] != data
          else { continue }
          last[window.windowNumber] = data
          let time = String(format: "%04d", Int(-start.timeIntervalSinceNow))
          try? data.write(to: folder.appending(path: "\(time)-\(window.windowNumber).png"))
        }
        try? await Task.sleep(for: .seconds(4))
      }
    }
  }

  extension Optional {
    fileprivate func asyncMap<Other>(_ change: (Wrapped) async -> Other) async -> Other? {
      guard let self else { return nil }
      return await change(self)
    }
  }
#endif
