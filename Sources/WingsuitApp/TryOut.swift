#if DEBUG
  import AppCore
  import AppKit
  import WingsuitCore

  /// The whole app, bar and all, in a home of its own: it's told something as if somebody had typed it, and takes pictures of its own windows meanwhile.
  ///
  ///     open -n --env WINGSUIT_HOME=HOME --env KAIDO_PLACE=PROJECTS Kaido.app --args --bar --pictures FOLDER --end 600 --say "Build me …" "@300 open it"
  @MainActor
  enum TryOut {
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
          coordinator.submit(words)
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
#endif
