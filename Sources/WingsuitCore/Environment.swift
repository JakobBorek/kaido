import Foundation
import os

public enum AppIdentity {
  /// What the user sees and says. This line is all it takes to rename the app: the scripts read it, too.
  public static let name = "Kaido"
  /// How speech recognition may write the name.
  private static let mishearings = ["caido", "kydo", "kaito", "kyto", "kaidu"]
  /// The project's own name. The data folder, the bundle ID and the code keep it, so a new name costs
  /// nobody their settings, key or permissions.
  public static let codename = "Wingsuit"
  /// In Application Support. `scripts/remix.sh` gives every remix its own.
  public static let dataFolder = "Wingsuit"
  /// Where the source is, for everybody who wants to follow or remix it.
  public static let source = URL(string: "https://github.com/JakobBorek/kaido")!
  /// What speech recognition makes of the name.
  public static let heardAs = [
    "kato", "cato", "kado", "cado", "kido", "kaito", "kayto", "kaidu", "kaidou", "kyto", "kairo",
  ]
  /// Real words that only mean the app after "hey".
  public static let heardAfterHey = ["cairo", "kyoto", "credo", "kite", "kate"]
  /// Every name somebody might use for the app, in lower case.
  public static let spokenNames: Set<String> =
    Set([name.lowercased(), codename.lowercased()] + mishearings)
  public static let bundleID = "dev.wingsuit.app"
  public static let fixtureBundleID = "dev.wingsuit.fixture"
}

/// Where Wingsuit keeps its files. `WINGSUIT_HOME` moves everything, so tests never touch the
/// user's data. Folders are created on first use.
public enum AppPaths {
  /// `~/Library/Application Support/Wingsuit`
  public static var home: URL {
    if let override = ProcessInfo.processInfo.environment["WINGSUIT_HOME"], !override.isEmpty {
      return folder(URL(filePath: override, directoryHint: .isDirectory))
    }
    return folder(
      URL.applicationSupportDirectory.appending(
        path: AppIdentity.dataFolder, directoryHint: .isDirectory)
    )
  }

  /// A copy with a home of its own is there to try something. It stays away from what there's only one of, like the user's phone.
  public static var isElsewhere: Bool {
    ProcessInfo.processInfo.environment["WINGSUIT_HOME"]?.isEmpty == false
  }

  public static var models: URL { folder(home.appending(path: "models")) }
  public static var logs: URL { folder(home.appending(path: "logs")) }
  public static var learning: URL { folder(home.appending(path: "learning")) }
  public static var adapters: URL { folder(home.appending(path: "adapters")) }
  public static var usage: URL { folder(home.appending(path: "usage")) }
  public static var chats: URL { folder(home.appending(path: "chats")) }

  private static func folder(_ url: URL) -> URL {
    // Only the user may read what's inside.
    try? FileManager.default.createDirectory(
      at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return url
  }
}

/// Finds files bundled with a module, both inside Wingsuit.app and when running from `.build`.
///
/// Use this instead of `Bundle.module`, which looks next to the app's executable rather than in
/// Contents/Resources and then falls back to a path on the build machine.
public enum ResourceLocator {
  /// `path` is relative to the module's resources, e.g. `Fonts/Caveat.ttf`.
  public static func url(forResource path: String, inModule module: String) -> URL? {
    let bundleName = "\(AppIdentity.codename)_\(module).bundle"
    var folders: [URL] = []
    if let resources = Bundle.main.resourceURL { folders.append(resources) }
    folders.append(Bundle.main.bundleURL)
    // Tests: the main bundle is the test helper, and the resource bundle sits beside the test bundle
    // this code was linked into.
    folders.append(Bundle(for: CodeAnchor.self).bundleURL.deletingLastPathComponent())
    if let executable = Bundle.main.executableURL {
      folders.append(executable.resolvingSymlinksInPath().deletingLastPathComponent())
    }
    for folder in folders {
      let bundle = folder.appending(path: bundleName)
      for root in [bundle, bundle.appending(path: "Contents/Resources")] {
        let candidate = root.appending(path: path)
        if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
      }
    }
    return nil
  }
}

private final class CodeAnchor {}

/// Loggers for the system log, one per module: `Log.agent.info("…")`.
///
/// Never log typed text, transcripts, screen contents or keys here. Dynamic strings are private by
/// default; keep it that way. The user-visible action log is `ActionLogging`.
public enum Log {
  public static let app = logger("app")
  public static let perception = logger("perception")
  public static let watcher = logger("watcher")
  public static let actuation = logger("actuation")
  public static let overlay = logger("overlay")
  public static let voice = logger("voice")
  public static let agent = logger("agent")
  public static let provider = logger("provider")
  public static let instant = logger("instant")
  public static let tools = logger("tools")
  public static let safety = logger("safety")
  public static let learning = logger("learning")
  public static let interface = logger("interface")

  private static func logger(_ category: String) -> Logger {
    Logger(subsystem: AppIdentity.bundleID, category: category)
  }
}
