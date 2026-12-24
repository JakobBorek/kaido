import CryptoKit
import Foundation
import Testing
import WingsuitCore

@Suite struct UpdatesTests {
  private let key = Curve25519.Signing.PrivateKey()
  private var publicKey: String { key.publicKey.rawRepresentation.base64EncodedString() }

  private func list(_ host: String = "kaido.test") -> Data {
    Data(
      """
      {"releases": [
        {"version": "1.0.0", "build": 10, "date": "2026-12-24", "notes": ["First"], "size": 3,
         "url": "https://\(host)/a.zip", "sha256": "x", "minimumSystem": "26.0"},
        {"version": "1.1.0", "build": 12, "date": "2026-12-25", "notes": [], "size": 3,
         "url": "https://\(host)/b.zip", "sha256": "x", "minimumSystem": "26.4", "later": true}
      ]}
      """.utf8)
  }
  private func sign(_ data: Data) throws -> Data {
    Data((try key.signature(for: data).base64EncodedString() + "\n").utf8)
  }

  @Test func aSignedListIsReadNewestFirst() throws {
    let data = list()
    let found = try UpdateFeed.read(
      data, signature: sign(data), key: publicKey, hosts: ["kaido.test"])
    #expect(found.map(\.build) == [12, 10])
  }

  @Test func aChangedListIsRefused() throws {
    let signature = try sign(list())
    var changed = list()
    changed.replaceSubrange(changed.firstRange(of: Data("a.zip".utf8))!, with: Data("x.zip".utf8))
    let stranger = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
    for (data, proof, key) in [
      (changed, signature, publicKey), (list(), signature, stranger), (list(), Data(), publicKey),
      (list(), Data("abc".utf8), publicKey),
    ] {
      #expect(throws: UpdateError.notGenuine) {
        try UpdateFeed.read(data, signature: proof, key: key, hosts: ["kaido.test"])
      }
    }
  }

  @Test func downloadsComeFromTheSamePlace() throws {
    let data = list("elsewhere.test")
    #expect(throws: UpdateError.notGenuine) {
      try UpdateFeed.read(data, signature: sign(data), key: publicKey, hosts: ["kaido.test"])
    }
  }

  @Test func theBuiltInKeyIsWellFormed() throws {
    let raw = try #require(Data(base64Encoded: UpdateFeed.publicKey))
    #expect((try? Curve25519.Signing.PublicKey(rawRepresentation: raw)) != nil)
    #expect(UpdateFeed.address.scheme == "https")
  }

  @Test func olderSystemsAreToldSo() throws {
    let data = list()
    let new = try UpdateFeed.read(
      data, signature: sign(data), key: publicKey, hosts: ["kaido.test"])[
        0]
    func system(_ major: Int, _ minor: Int) -> OperatingSystemVersion {
      OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
    }
    #expect(!UpdateFeed.runs(new, on: system(26, 3)))
    #expect(UpdateFeed.runs(new, on: system(26, 4)) && UpdateFeed.runs(new, on: system(27, 0)))
  }
}
