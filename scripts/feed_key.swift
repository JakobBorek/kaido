// Signs the list of versions, so the app can tell it's really ours whatever happens to the website.
//   swift scripts/feed_key.swift new KEYFILE          makes a key, prints the public half
//   swift scripts/feed_key.swift public KEYFILE       prints the public half
//   swift scripts/feed_key.swift sign KEYFILE FILE    prints the signature of a file
import CryptoKit
import Foundation

let arguments = CommandLine.arguments.dropFirst().map { $0 }
guard arguments.count >= 2 else { fatalError("new, public or sign, and the key file") }
let file = URL(filePath: arguments[1])
if arguments[0] == "new" {
  // Whoever loses it can never update the copies that are out there. So never over an old one.
  precondition(!FileManager.default.fileExists(atPath: file.path), "there is a key already")
  let key = Curve25519.Signing.PrivateKey()
  FileManager.default.createFile(
    atPath: file.path, contents: Data(key.rawRepresentation.base64EncodedString().utf8),
    attributes: [.posixPermissions: 0o600])
  print(key.publicKey.rawRepresentation.base64EncodedString())
  exit(0)
}
let text = try String(contentsOf: file, encoding: .utf8)
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64Encoded: text)!)
if arguments[0] == "public" {
  print(key.publicKey.rawRepresentation.base64EncodedString())
} else {
  let data = try Data(contentsOf: URL(filePath: arguments[2]))
  print(try key.signature(for: data).base64EncodedString())
}
