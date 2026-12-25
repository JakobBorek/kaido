import Foundation

/// An account whose plan pays for the models: requests count against its usage limit, not against a credit.
public protocol PlanAccount: Sendable {
  /// The address of whoever is signed in.
  func current() async -> String?
  /// Opens the browser and waits until the user has agreed there.
  func signIn(opening open: @escaping @Sendable (URL) -> Void) async throws -> PlanSignIn
  func signOut() async
  /// What the plan offers and Wingsuit can work with, the most fitting first.
  func models() async throws -> [OfferedModel]
}

public struct PlanSignIn: Sendable, Equatable {
  public var email: String
  /// Nobody has signed in on this Mac before.
  public var isFirst: Bool

  public init(email: String, isFirst: Bool) {
    self.email = email
    self.isFirst = isFirst
  }
}

/// OpenAI lets apps use the ChatGPT plan of whoever signs in.
public enum ChatGPTPlan {
  public static let name = "ChatGPT"
  public static let base = URL(string: "https://api.openai.com/v1")!
  public static let usagePage = URL(string: "https://chatgpt.com/settings/usage")!
  /// Quick, and made for working with a screen. Used when the list of models doesn't come.
  public static let usualModel = "gpt-6.1-terra"

  public static func endpoint(model: String) -> CustomEndpoint {
    CustomEndpoint(baseURL: base, model: model, contextTokens: 400_000, usesPlan: true)
  }
}
