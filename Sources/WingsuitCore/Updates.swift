import CryptoKit
import Foundation

/// One published version of the app.
public struct Release: Codable, Sendable, Hashable, Identifiable {
  public var version: String
  /// Counts up with every version. Decides which one is newer.
  public var build: Int
  /// `2026-12-24`
  public var date: String
  public var notes: [String]
  public var url: URL
  public var size: Int
  /// Of the download, in lowercase hex.
  public var sha256: String
  /// The oldest macOS it runs on.
  public var minimumSystem: String
  public var id: Int { build }

  public init(
    version: String, build: Int, date: String, notes: [String], url: URL, size: Int,
    sha256: String, minimumSystem: String
  ) {
    self.version = version
    self.build = build
    self.date = date
    self.notes = notes
    self.url = url
    self.size = size
    self.sha256 = sha256
    self.minimumSystem = minimumSystem
  }
}

public enum UpdateError: Error, Sendable, Equatable {
  case offline
  /// The list or the download isn't what was published.
  case notGenuine
  case needsNewerSystem(String)
  /// The app is somewhere it can't replace itself, such as the Downloads folder.
  case notInApplications
  case failed

  public var words: String {
    switch self {
    case .offline: "The website can't be reached. Check your internet connection."
    case .notGenuine: "The download isn't genuine, so nothing was changed."
    case .needsNewerSystem(let system): "This version needs macOS \(system) or later."
    case .notInApplications:
      "Move \(AppIdentity.name) to your Applications folder and open it from there first."
    case .failed: "That didn't work, and nothing was changed. Please try again."
    }
  }
}

/// Where versions come from. The list is signed with a key that only the maker has, and it holds the fingerprint
/// of every download. So the website could be taken over and still not hand out a false version.
public enum UpdateFeed {
  public static let address = URL(
    string: "https://kaido-assistant.vercel.app/updates/releases.json")!
  /// Next to the list, with this at the end.
  public static let signatureSuffix = ".sig"
  public static let publicKey = "QTSDWYQkTZLgfIcuQLLZM0RD2195SUpU7g+RLWdVHaY="

  /// A remix has no key and takes no updates: they would put the original in its place.
  public static var isOn: Bool { !publicKey.isEmpty }
  /// The list comes from the website, the versions themselves from GitHub.
  public static let hosts: Set<String> = [address.host() ?? "", "github.com"]

  private struct List: Codable { var releases: [Release] }

  /// The versions, newest first. Throws unless the signature fits and every download comes from `hosts`.
  public static func read(
    _ data: Data, signature: Data, key: String = publicKey, hosts: Set<String> = hosts
  ) throws(UpdateError) -> [Release] {
    guard let raw = Data(base64Encoded: key),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
      let text = String(data: signature, encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines),
      let signature = Data(base64Encoded: text), key.isValidSignature(signature, for: data),
      let list = try? JSONDecoder().decode(List.self, from: data),
      list.releases.allSatisfy({ $0.url.scheme == "https" && hosts.contains($0.url.host() ?? "") })
    else { throw .notGenuine }
    return list.releases.sorted { $0.build > $1.build }
  }

  public static func isGenuine(_ download: Data, _ release: Release) -> Bool {
    download.count == release.size
      && SHA256.hash(data: download).map { String(format: "%02x", $0) }.joined() == release.sha256
  }

  public static func runs(_ release: Release, on system: OperatingSystemVersion) -> Bool {
    let parts = release.minimumSystem.split(separator: ".").compactMap { Int($0) }
    let needed = (parts.first ?? 0, parts.count > 1 ? parts[1] : 0)
    return (system.majorVersion, system.minorVersion) >= needed
  }
}

public protocol Updating: Sendable {
  /// The build that's running.
  var current: Int { get }
  func releases() async throws -> [Release]
  /// Loads the version, checks it, puts it in the place of this one and starts it. Newer or older makes no
  /// difference. Returns when the app is about to quit.
  func install(_ release: Release, progress: @escaping @Sendable (Double) -> Void) async throws
}
