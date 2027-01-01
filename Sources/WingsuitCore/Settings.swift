import Foundation
import Synchronization

public enum BarCorner: String, Sendable, Hashable, Codable, CaseIterable {
  case topLeft, topCenter, topRight
}

/// Light or dark, or whatever the Mac is set to.
public enum AppAppearance: String, Sendable, Hashable, Codable, CaseIterable {
  case system, light, dark
}

/// Any other place the user dragged the bar to: the middle of its icon, as a share of the display from
/// the top left. So it's in the same place on every display and after a change of resolution.
public struct BarSpot: Sendable, Hashable, Codable {
  public var x: Double
  public var y: Double

  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }
}

/// Another company's models or a server on this Mac, over the chat-completions interface.
public struct CustomEndpoint: Sendable, Hashable, Codable {
  public var baseURL: URL
  public var model: String
  /// What the model costs, for the spending limits. Nil on this Mac, where it's free, and with a plan.
  public var price: ModelPrice?
  /// How much it takes in at once, when the service says so.
  public var contextTokens: Int?
  /// The user's ChatGPT plan pays (`PlanAccount`), so there's no key and no price.
  public var usesPlan: Bool?
  /// What the plan offers, the quickest first.
  public var planModels: [String]?
  /// For complex tasks, while `model` does the simple ones. Nil when the user wants one model for everything.
  public var smarterModel: String?

  public init(
    baseURL: URL, model: String, price: ModelPrice? = nil, contextTokens: Int? = nil,
    usesPlan: Bool? = nil
  ) {
    self.baseURL = baseURL
    self.model = model
    self.price = price
    self.contextTokens = contextTokens
    self.usesPlan = usesPlan
  }

  public var isFree: Bool { usesPlan == true || price == nil && isLoopback }

  /// Elsewhere only encrypted, on this Mac also without.
  public static func isAllowed(_ url: URL) -> Bool {
    isLoopback(url)
      || (url.scheme?.lowercased() == "https" && url.user == nil && url.password == nil
        && !(url.host()?.isEmpty ?? true))
  }

  /// What to call it in the interface.
  public var name: String {
    usesPlan == true
      ? ChatGPTPlan.name
      : ModelService.at(baseURL)?.name
        ?? (isLoopback
          ? ModelService.onThisMac.first { URL(string: $0.address)?.port == baseURL.port }?.name
            ?? "Server on this Mac" : baseURL.host() ?? "")
  }

  /// This Mac: `localhost`, `127.0.0.0/8` or `::1`, over http or https. Checks the
  /// written host, never DNS, so a name can't be pointed elsewhere.
  public var isLoopback: Bool { Self.isLoopback(baseURL) }

  public static func isLoopback(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
      url.user == nil, url.password == nil, let host = url.host(percentEncoded: false)
    else { return false }
    let name = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    if name == "localhost" || name == "::1" { return true }
    let parts = name.split(separator: ".", omittingEmptySubsequences: false)
    return parts.count == 4 && parts[0] == "127" && parts.allSatisfy { UInt8($0) != nil }
  }
}

/// Everything the user can change (§2.21i). The API key isn't here: it lives in the Keychain.
///
/// New fields need a default in `init(from:)`, so older files keep loading.
public struct WingsuitSettings: Sendable, Hashable, Codable {
  public var shortcut = KeyCombo.optionUp
  public var engine = EngineKind.claude
  /// What was in use before the switch in the menu bar was set to this Mac.
  public var engineBefore: EngineKind?
  public var modelSpeed = ModelSpeed.standard
  public var actionSpeed = ActionSpeed.balanced
  /// Settings → Advanced: model. Nil follows `modelSpeed`.
  public var claudeModel: String?
  /// ID from `models.lock`. Nil means its default.
  public var localModel: String?
  /// The provider in use while `engine` is `.custom`: the ChatGPT plan or one of `providers`. Whatever is chosen here is remembered,
  /// so switching away and back loses nothing.
  public var customEndpoint: CustomEndpoint? { didSet { remember(customEndpoint) } }
  /// Every other company or server the user has added.
  public internal(set) var providers: [CustomEndpoint] = []
  /// The user's plan with its models, also while something else is in use.
  public internal(set) var planEndpoint: CustomEndpoint?
  /// Quicker replies on a ChatGPT plan, for more of its limit.
  public var usesFastPlan = true
  /// While Claude's account can't pay, tasks go to the ChatGPT plan the user is signed in with.
  public var usesPlanAsBackup = true
  /// Pictures come from a stronger Claude model than everything else.
  public var drawsWithBetterModel = true
  public var customInstructions = ""
  /// How messages written for the user should sound.
  public var writingStyle = WritingStyle()
  /// How Wingsuit talks to the user, in their words.
  public var manner = ""
  public var appearance = AppAppearance.system
  /// Shows what goes on inside, for people who want to build on it.
  public var isDeveloperMode = false
  /// What the user told Wingsuit to remember, oldest first.
  public var memories: [MemoryNote] = []
  /// Whether finished tasks are kept, so they come to mind when the user gets near them again.
  public var remembersTasks = true
  /// Words the recognizer doesn't know are shown to the model with their sentence, also in a dictation. Off, because a dictation stays on this Mac
  /// unless somebody wants it otherwise.
  public var checksNames = false
  public var skills: [Skill] = []
  /// Names and words speech recognition can't know, oldest first.
  public var vocabulary: [VocabularyWord] = []
  public var voiceOnStart = true
  /// "Hey Kaido" opens it. The microphone is on all the time then, so nobody gets it without asking.
  public var listensForName = false
  public var spokenReplies = false
  public var speechEngine = SpeechEngineKind.parakeet
  /// Turns what the Mac plays down while the user speaks.
  public var lowersMusic = true
  /// With wireless headphones the Mac's own microphone listens. Theirs would turn the music into a phone call.
  public var sparesHeadphones = true
  /// Leaves out people who talk further away from the microphone.
  public var hearsOnlyNearVoice = true
  /// The user's voice as numbers, once they have taught it. Stays on this Mac.
  public var voiceProfile: [Float]?
  /// Leaves out everybody whose voice isn't the user's.
  public var hearsOnlyOwnVoice = true
  public var sounds = true
  public var weeklyBudgetUSD = 20.0
  /// The most that may be spent in a day. Nil means only the week counts.
  public var dailyLimitUSD: Double?
  public var showsDockIcon = true
  /// Where new coding projects go. Nil is `~/Developer`, or `~/Projects` where that isn't there.
  public var codingFolder: String?
  /// The name of the Telegram bot that belongs to the user, and the one chat it talks to. The key is in the Keychain.
  public var phoneBot: String?
  public var phoneChat: Int?
  /// What's written or said there is done on the Mac, like anything typed into the bar. With this it's only about coding projects.
  public var phoneOnlyCodes = false
  public var keepsSessionLogs = false
  /// Consent to on-device learning (§5b). Nothing is recorded without it.
  public var isLearningEnabled = false
  /// Shows what the user said or dictated above the answer. Off: only what the app does and says.
  public var showsOwnWords = false
  /// Where it opens, every time. Dragged away, it stays there until it's closed.
  public var homeCorner = BarCorner.topCenter
  /// The colour the user asked for in words. Nil means marker red.
  public var annotationColor: AnnotationColor?
  /// Asks the website once a day whether there's a newer version.
  public var checksForUpdates = true
  /// The newest build the user has knowingly gone back from. Nobody mentions it again.
  public var declinedBuild = 0
  public var hasCompletedOnboarding = false
  /// Where onboarding resumes after the relaunch that Screen Recording requires.
  public var onboardingStep = 0

  public init() {}

  /// Where new coding projects go.
  public var codingPlace: URL {
    if let codingFolder { return URL(filePath: codingFolder) }
    let home = FileManager.default.homeDirectoryForCurrentUser
    let usual = home.appending(path: "Developer")
    return FileManager.default.fileExists(atPath: usual.path)
      ? usual : home.appending(path: "Projects")
  }

  /// Whether tasks cost money, so the limits count.
  public var isPaid: Bool {
    switch engine {
    case .claude: true
    case .local: false
    case .custom: !(customEndpoint?.isFree ?? true)
    }
  }

  /// The same settings with the plan in Claude's place. Nil when there's no plan to use.
  public var onBackupPlan: WingsuitSettings? {
    guard engine == .claude, usesPlanAsBackup, let planEndpoint else { return nil }
    var settings = self
    settings.customEndpoint = planEndpoint
    settings.engine = .custom
    return settings
  }

  mutating func remember(_ endpoint: CustomEndpoint?) {
    guard let endpoint else { return }
    if endpoint.usesPlan == true {
      planEndpoint = endpoint
    } else if let index = providers.firstIndex(where: { $0.baseURL == endpoint.baseURL }) {
      providers[index] = endpoint
    } else {
      providers.append(endpoint)
    }
  }

  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    let defaults = WingsuitSettings()
    // A damaged or unknown value falls back to its default instead of losing every setting.
    func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
      (try? values.decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
    shortcut = read(.shortcut, defaults.shortcut)
    engine = read(.engine, defaults.engine)
    engineBefore = (try? values.decodeIfPresent(EngineKind.self, forKey: .engineBefore)) ?? nil
    modelSpeed = read(.modelSpeed, defaults.modelSpeed)
    actionSpeed = read(.actionSpeed, defaults.actionSpeed)
    claudeModel = (try? values.decodeIfPresent(String.self, forKey: .claudeModel)) ?? nil
    localModel = (try? values.decodeIfPresent(String.self, forKey: .localModel)) ?? nil
    customEndpoint =
      (try? values.decodeIfPresent(CustomEndpoint.self, forKey: .customEndpoint)) ?? nil
    providers = read(.providers, defaults.providers)
    planEndpoint = (try? values.decodeIfPresent(CustomEndpoint.self, forKey: .planEndpoint)) ?? nil
    // Saved before there could be several.
    remember(customEndpoint)
    customInstructions = read(.customInstructions, defaults.customInstructions)
    writingStyle = read(.writingStyle, defaults.writingStyle)
    manner = read(.manner, defaults.manner)
    appearance = read(.appearance, defaults.appearance)
    isDeveloperMode = read(.isDeveloperMode, defaults.isDeveloperMode)
    drawsWithBetterModel = read(.drawsWithBetterModel, defaults.drawsWithBetterModel)
    memories = read(.memories, defaults.memories)
    remembersTasks = read(.remembersTasks, defaults.remembersTasks)
    checksNames = read(.checksNames, defaults.checksNames)
    skills = read(.skills, defaults.skills)
    vocabulary = read(.vocabulary, defaults.vocabulary)
    voiceOnStart = read(.voiceOnStart, defaults.voiceOnStart)
    listensForName = read(.listensForName, defaults.listensForName)
    usesFastPlan = read(.usesFastPlan, defaults.usesFastPlan)
    usesPlanAsBackup = read(.usesPlanAsBackup, defaults.usesPlanAsBackup)
    spokenReplies = read(.spokenReplies, defaults.spokenReplies)
    speechEngine = read(.speechEngine, defaults.speechEngine)
    lowersMusic = read(.lowersMusic, defaults.lowersMusic)
    sparesHeadphones = read(.sparesHeadphones, defaults.sparesHeadphones)
    hearsOnlyNearVoice = read(.hearsOnlyNearVoice, defaults.hearsOnlyNearVoice)
    voiceProfile = (try? values.decodeIfPresent([Float].self, forKey: .voiceProfile)) ?? nil
    hearsOnlyOwnVoice = read(.hearsOnlyOwnVoice, defaults.hearsOnlyOwnVoice)
    sounds = read(.sounds, defaults.sounds)
    weeklyBudgetUSD = read(.weeklyBudgetUSD, defaults.weeklyBudgetUSD)
    dailyLimitUSD = (try? values.decodeIfPresent(Double.self, forKey: .dailyLimitUSD)) ?? nil
    showsDockIcon = read(.showsDockIcon, defaults.showsDockIcon)
    codingFolder = (try? values.decodeIfPresent(String.self, forKey: .codingFolder)) ?? nil
    phoneBot = (try? values.decodeIfPresent(String.self, forKey: .phoneBot)) ?? nil
    phoneChat = (try? values.decodeIfPresent(Int.self, forKey: .phoneChat)) ?? nil
    phoneOnlyCodes = read(.phoneOnlyCodes, defaults.phoneOnlyCodes)
    keepsSessionLogs = read(.keepsSessionLogs, defaults.keepsSessionLogs)
    isLearningEnabled = read(.isLearningEnabled, defaults.isLearningEnabled)
    showsOwnWords = read(.showsOwnWords, defaults.showsOwnWords)
    homeCorner = read(.homeCorner, defaults.homeCorner)
    annotationColor =
      (try? values.decodeIfPresent(AnnotationColor.self, forKey: .annotationColor)) ?? nil
    checksForUpdates = read(.checksForUpdates, defaults.checksForUpdates)
    declinedBuild = read(.declinedBuild, defaults.declinedBuild)
    hasCompletedOnboarding = read(.hasCompletedOnboarding, defaults.hasCompletedOnboarding)
    onboardingStep = read(.onboardingStep, defaults.onboardingStep)
  }
}

/// Reads and changes settings. Only the user's own actions in the interface may call `update`:
/// the agent never changes Wingsuit's settings (§10).
public protocol SettingsStoring: Sendable {
  var current: WingsuitSettings { get }
  /// Applies the change atomically, saves it and tells every listener.
  func update(_ change: @Sendable (inout WingsuitSettings) -> Void)
  /// The new settings after each change.
  func changes() -> AsyncStream<WingsuitSettings>
}

/// Keeps settings in `UserDefaults` as one JSON value.
public final class UserDefaultsSettingsStore: SettingsStoring {
  private static let key = "settings"

  private struct Storage: @unchecked Sendable {
    // UserDefaults is documented as thread-safe but isn't marked Sendable.
    var defaults: UserDefaults
  }

  private let storage: Storage
  private let state: Mutex<WingsuitSettings>
  private let broadcaster = Broadcaster<WingsuitSettings>()

  public init(defaults: UserDefaults = .standard) {
    storage = Storage(defaults: defaults)
    let saved = defaults.data(forKey: Self.key)
      .flatMap { try? JSONDecoder().decode(WingsuitSettings.self, from: $0) }
    state = Mutex(saved ?? WingsuitSettings())
  }

  public var current: WingsuitSettings { state.withLock { $0 } }

  public func update(_ change: @Sendable (inout WingsuitSettings) -> Void) {
    let updated: WingsuitSettings? = state.withLock { settings in
      let before = settings
      change(&settings)
      guard settings != before else { return nil }
      if let data = try? JSONEncoder().encode(settings) {
        storage.defaults.set(data, forKey: Self.key)
      }
      return settings
    }
    if let updated { broadcaster.send(updated) }
  }

  public func changes() -> AsyncStream<WingsuitSettings> { broadcaster.subscribe() }
}
