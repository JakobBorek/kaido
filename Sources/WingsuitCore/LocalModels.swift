import Foundation

/// `config/models.lock`: the exact files of every model Wingsuit can download.
public struct ModelsLock: Sendable, Hashable, Codable {
  public var version: Int
  public var models: [LocalModelSpec]

  public init(version: Int = 1, models: [LocalModelSpec]) {
    self.version = version
    self.models = models
  }

  public func model(id: String?) -> LocalModelSpec? {
    if let id { return models.first { $0.id == id } }
    return models.first { $0.isDefault && $0.role == .action }
  }
}

public struct LocalModelSpec: Sendable, Hashable, Codable, Identifiable {
  public enum Role: String, Sendable, Hashable, Codable { case action, speech, embedding }
  public enum Runtime: String, Sendable, Hashable, Codable { case llamaCpp, mlx, coreML }

  /// How the model writes its actions, which decides the adapter that reads them.
  public enum ActionFormat: String, Sendable, Hashable, Codable {
    case guiOwl, uiTARS
    /// Calls the app's own tools by name, from the list of what's on the screen.
    case tools
    /// Trained for this app: knows the tools, and calls them in short lines.
    case lines
  }

  public var id: String
  public var displayName: String
  public var role: Role
  public var runtime: Runtime
  public var actionFormat: ActionFormat?
  /// Hugging Face repository and the exact commit the files come from.
  public var repository: String
  public var revision: String
  public var license: String
  public var files: [ModelFile]
  /// Memory with the model loaded, measured on the target Mac.
  public var residentMegabytes: Int
  public var isDefault: Bool
  /// What it's good at, in a few words for the user.
  public var about: String?

  public init(
    id: String, displayName: String, role: Role, runtime: Runtime, actionFormat: ActionFormat?,
    repository: String, revision: String, license: String, files: [ModelFile],
    residentMegabytes: Int, isDefault: Bool = false, about: String? = nil
  ) {
    self.id = id
    self.displayName = displayName
    self.role = role
    self.runtime = runtime
    self.actionFormat = actionFormat
    self.repository = repository
    self.revision = revision
    self.license = license
    self.files = files
    self.residentMegabytes = residentMegabytes
    self.isDefault = isDefault
    self.about = about
  }

  public var downloadBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

  /// What a model learned later, apart from the model itself. The first is what it can't do without. Whatever comes after it is about something else, and
  /// each request goes to one of them.
  public var addOns: [ModelFile] { files.filter { $0.path.hasSuffix(".lora.gguf") } }
  public var addOn: ModelFile? { addOns.first }
}

public struct ModelFile: Sendable, Hashable, Codable {
  /// Relative to the model's folder.
  public var path: String
  public var url: URL
  public var sha256: String
  public var bytes: Int64
  /// What's left once the app has taken out what it can't use. Nil leaves the file as it came.
  public var slim: Slim?

  public struct Slim: Sendable, Hashable, Codable {
    public var sha256: String
    public var bytes: Int64

    public init(sha256: String, bytes: Int64) {
      self.sha256 = sha256
      self.bytes = bytes
    }
  }

  public init(path: String, url: URL, sha256: String, bytes: Int64, slim: Slim? = nil) {
    self.path = path
    self.url = url
    self.sha256 = sha256
    self.bytes = bytes
    self.slim = slim
  }

  /// Whether a file of this size is the whole file, as it came or slim.
  public func isWhole(_ size: Int64?) -> Bool {
    size == bytes || size != nil && size == slim?.bytes
  }
}

public enum ModelInstallState: Sendable, Hashable {
  case notInstalled
  case partial(bytes: Int64)
  case installed(URL)
}

public struct DownloadProgress: Sendable, Hashable {
  public enum Phase: Sendable, Hashable { case downloading, verifying, finished }
  public var phase: Phase
  public var receivedBytes: Int64
  public var totalBytes: Int64
  public var bytesPerSecond: Double

  public init(phase: Phase, receivedBytes: Int64, totalBytes: Int64, bytesPerSecond: Double = 0) {
    self.phase = phase
    self.receivedBytes = receivedBytes
    self.totalBytes = totalBytes
    self.bytesPerSecond = bytesPerSecond
  }

  public var fraction: Double {
    totalBytes > 0 ? min(1, Double(receivedBytes) / Double(totalBytes)) : 0
  }
}

public enum ModelDownloadError: Error, Sendable, Equatable {
  case notEnoughDiskSpace(neededBytes: Int64, availableBytes: Int64)
  case checksumMismatch(String)
  case network(String)
  case cancelled
}

/// Downloads the models in the lock file. Implemented in `LocalProvider`.
public protocol ModelInstalling: Sendable {
  func catalog() -> ModelsLock

  func state(of model: LocalModelSpec) async -> ModelInstallState

  /// Downloads what's missing, resuming partial files, and verifies every SHA-256 before the model
  /// counts as installed. Checks disk space first. Cancelling keeps what's there for later.
  func install(_ model: LocalModelSpec) -> AsyncThrowingStream<DownloadProgress, any Error>

  func remove(_ model: LocalModelSpec) async throws
}

public struct LocalMessage: Sendable, Hashable {
  public enum Role: String, Sendable, Hashable { case system, user, assistant }
  public enum Part: Sendable, Hashable {
    case text(String)
    case image(EncodedImage)
  }

  public var role: Role
  public var parts: [Part]

  public init(role: Role, parts: [Part]) {
    self.role = role
    self.parts = parts
  }
}

public struct LocalGenerationRequest: Sendable {
  public var messages: [LocalMessage]
  public var maxTokens: Int
  public var temperature: Double
  public var stop: [String]

  public init(
    messages: [LocalMessage], maxTokens: Int = 512, temperature: Double = 0, stop: [String] = []
  ) {
    self.messages = messages
    self.maxTokens = maxTokens
    self.temperature = temperature
    self.stop = stop
  }
}

public struct LocalGenerationStats: Sendable, Hashable {
  public var promptTokens: Int
  /// Prompt tokens served from the runtime's cache.
  public var cachedTokens: Int
  public var outputTokens: Int
  public var timeToFirstToken: Duration
  public var tokensPerSecond: Double

  public init(
    promptTokens: Int, cachedTokens: Int, outputTokens: Int, timeToFirstToken: Duration,
    tokensPerSecond: Double
  ) {
    self.promptTokens = promptTokens
    self.cachedTokens = cachedTokens
    self.outputTokens = outputTokens
    self.timeToFirstToken = timeToFirstToken
    self.tokensPerSecond = tokensPerSecond
  }
}

public enum LocalGenerationEvent: Sendable, Hashable {
  case text(String)
  case finished(LocalGenerationStats)
}

/// Runs a vision-language model on this Mac. Implemented in `LocalProvider`, once per runtime
/// (llama.cpp, MLX) and once for custom OpenAI-compatible servers.
///
/// Servers listen on a loopback port with a random token and end with the app.
public protocol LocalRuntime: Sendable {
  var isLoaded: Bool { get }

  /// Starts the runtime with the model at `folder` and warms it up. `adapters` are trained LoRAs, in the order of the model's files.
  func load(_ model: LocalModelSpec, at folder: URL, adapters: [URL]) async throws

  func unload() async

  /// Streams text. The static start of the prompt should come from the runtime's cache.
  func generate(
    _ request: LocalGenerationRequest
  ) -> AsyncThrowingStream<LocalGenerationEvent, any Error>

  /// Memory used by the runtime's process.
  func residentMegabytes() async -> Int?
}
