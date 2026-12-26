import Foundation
import Observation
import WingsuitCore

/// Connecting the phone: the user makes a bot of their own in Telegram, and shows it that they're the one it belongs to.
@MainActor
@Observable
final class PhoneModel {
  enum Step: Equatable {
    case off, checking
    /// The bot is known. Now the user presses Start on their phone.
    case waiting(URL)
    case connected
  }

  private(set) var step = Step.off
  private(set) var problem: String?
  private(set) var isGreeting = false
  var key = ""

  @ObservationIgnored private let settings: SettingsMirror
  @ObservationIgnored private let secrets: any SecretStoring
  @ObservationIgnored private let line: (any PhoneConnecting)?
  @ObservationIgnored private var waiting: Task<Void, Never>?

  /// Where bots are made. The user does that themselves, and gets the key there.
  static let maker = URL(string: "https://t.me/BotFather")!

  init(settings: SettingsMirror, secrets: any SecretStoring, line: (any PhoneConnecting)?) {
    (self.settings, self.secrets, self.line) = (settings, secrets, line)
    if settings.values.phoneChat != nil { step = .connected }
  }

  var isAvailable: Bool { line != nil }
  var bot: String? { settings.values.phoneBot }

  func connect() async {
    guard let line else { return }
    let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !key.isEmpty else { return }
    (step, problem) = (.checking, nil)
    do {
      let name = try await line.name(of: key)
      try secrets.save(key, as: .phoneBotKey)
      settings.set(\.phoneBot, to: name)
      settings.set(\.phoneChat, to: nil)
      self.key = ""
      let connections = line.connections()
      guard let link = await line.invitation(to: name) else { return fail("Please try again.") }
      step = .waiting(link)
      waiting?.cancel()
      waiting = Task { [weak self] in
        for await chat in connections {
          guard let self, !Task.isCancelled else { return }
          self.settings.set(\.phoneChat, to: chat)
          self.step = .connected
          return
        }
      }
    } catch {
      fail(Self.words(error))
    }
  }

  func greet() async {
    guard let line else { return }
    isGreeting = true
    defer { isGreeting = false }
    do {
      try await line.greet()
      problem = nil
    } catch { problem = Self.words(error) }
  }

  func disconnect() async {
    waiting?.cancel()
    await line?.stop()
    try? secrets.delete(.phoneBotKey)
    settings.set(\.phoneBot, to: nil)
    settings.set(\.phoneChat, to: nil)
    settings.set(\.takesPhoneTasks, to: false)
    (step, problem) = (.off, nil)
  }

  private func fail(_ words: String) { (step, problem) = (.off, words) }

  private static func words(_ error: any Error) -> String {
    (error as? any PhoneProblem)?.message ?? "That didn’t work. Please try again."
  }
}
