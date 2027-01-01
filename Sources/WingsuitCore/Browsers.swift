import AppKit
import Synchronization

/// Which apps are web browsers: the well-known ones, the one that opens links on this Mac, and all that say so themselves. Whoever uses one nobody has
/// heard of would find the words searched for on the page instead of the web otherwise.
public enum Browsers {
  private static let known = [
    "com.apple.safari", "com.google.chrome", "org.mozilla.", "com.microsoft.edgemac", "com.brave.",
    "company.thebrowser.", "com.operasoftware.", "com.vivaldi.", "org.chromium.", "com.kagi.",
    "app.zen-browser", "com.duckduckgo.", "org.torproject.", "com.openai.atlas",
    "ai.perplexity.comet",
  ]
  /// What this Mac has besides those.
  private static let others = Mutex<Set<String>>([])

  public static func isOne(_ bundleID: String?) -> Bool {
    guard let id = bundleID?.lowercased(), !id.isEmpty else { return false }
    return known.contains(where: id.hasPrefix) || others.withLock { $0.contains(id) }
  }

  /// Looks through the apps that open web pages. A terminal does so too, but nobody makes it the one for all links.
  public static func look() {
    guard let page = URL(string: "https://example.com") else { return }
    let usual = NSWorkspace.shared.urlForApplication(toOpen: page).flatMap(Bundle.init(url:))
    let all = NSWorkspace.shared.urlsForApplications(toOpen: page).compactMap(Bundle.init(url:))
      .filter {
        ($0.object(forInfoDictionaryKey: "NSUserActivityTypes") as? [String] ?? [])
          .contains(NSUserActivityTypeBrowsingWeb)
      }
    note((all + [usual].compactMap { $0 }).compactMap(\.bundleIdentifier))
  }

  static func note(_ bundleIDs: [String]) {
    others.withLock { $0.formUnion(bundleIDs.map { $0.lowercased() }) }
  }
}
