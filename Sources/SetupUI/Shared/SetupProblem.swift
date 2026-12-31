import Foundation
import WingsuitCore

/// Something that went wrong, in words the user can act on.
struct SetupProblem: Equatable, Sendable {
  struct Link: Equatable, Sendable {
    var title: String
    var url: URL
  }

  var message: String
  var link: Link?
  /// Trying again without changing anything may help.
  var canRetry = false
}

enum SetupLinks {
  static let keys = URL(string: "https://platform.claude.com/settings/keys")
  static let billing = URL(string: "https://platform.claude.com/settings/billing")
  static let privacy = URL(string: "https://platform.claude.com/settings/privacy")
  /// Where the owner of a Claude plan links the credit that comes with it.
  static let planCredit = URL(string: "https://claude.ai/settings/billing")
  static let planCreditHelp = URL(
    string:
      "https://support.claude.com/en/articles/17154008-monthly-api-credits-for-max-ultra-and-team-plans"
  )

  static func link(_ title: String, _ url: URL?) -> SetupProblem.Link? {
    url.map { SetupProblem.Link(title: title, url: $0) }
  }
}

extension SetupProblem {
  /// Explains why a key couldn't be checked. Never repeats what the server or the user wrote, which
  /// could contain the key.
  init(checkingKey error: any Error) {
    switch error as? ProviderError {
    case .missingCredential:
      self.init(message: "Paste your key first.")
    case .invalidCredential:
      self.init(
        message: "Claude didn’t accept this key. Make sure you copied all of it and that it’s "
          + "still active.", link: SetupLinks.link("Open Your Keys", SetupLinks.keys))
    case .billing:
      self.init(
        message: "The key is right, but the account has no credit. Add some, then try again.",
        link: SetupLinks.link("Open Billing", SetupLinks.billing), canRetry: true)
    case .dataRetentionRequired:
      self.init(
        message:
          "Your organization’s data retention setting doesn’t allow the models \(AppIdentity.name) "
          + "uses. An administrator can change it.",
        link: SetupLinks.link("Open Privacy Settings", SetupLinks.privacy), canRetry: true)
    case .network, .streamInterrupted:
      self.init(
        message: "Claude can’t be reached. Check your internet connection and try again.",
        canRetry: true)
    case .rateLimited:
      self.init(
        message: "There were too many requests. Wait a minute and try again.", canRetry: true)
    case .overloaded:
      self.init(message: "Claude is busy right now. Try again in a minute.", canRetry: true)
    case .server(let status, _):
      self.init(
        message: "Claude has a problem right now (error \(status)). Try again in a minute.",
        canRetry: true)
    default:
      self.init(message: "The key couldn’t be checked. Try again.", canRetry: true)
    }
  }

  static let keychainLocked = SetupProblem(
    message: "The Keychain is locked, so the key can’t be saved. Unlock it and try again.",
    canRetry: true)
}
