import WingsuitCore

/// The models Wingsuit can work with, from the free `GET /v1/models`.
enum ModelList {
  /// Newest first, as the API sorts them.
  static func load(from transport: any WireTransport) async throws -> [ModelInfo] {
    var models: [ModelInfo] = []
    var path = "/v1/models?limit=1000"
    // One page holds everything today. The limit only stops a server that never ends its list.
    for _ in 0..<10 {
      let page = try await transport.fetch(path: path, headers: [:])
      models += (page["data"]?.arrayValue ?? []).compactMap { model(from: $0) }
      guard page["has_more"]?.boolValue == true, let last = page["last_id"]?.stringValue else {
        break
      }
      path = "/v1/models?limit=1000&after_id=\(last)"
    }
    return models
  }

  static func model(from entry: JSONValue) -> ModelInfo? {
    guard let id = entry["id"]?.stringValue, !id.isEmpty, canOperateTheMac(entry, id: id),
      entry["lifecycle"]?.stringValue != "retired"
    else { return nil }
    let name = entry["display_name"]?.stringValue ?? ""
    return ModelInfo(id: id, displayName: name.isEmpty ? id : name)
  }

  /// Every request sends pictures, adaptive thinking and the computer toolset. A model without one
  /// of them would refuse them all, so it isn't offered.
  private static func canOperateTheMac(_ entry: JSONValue, id: String) -> Bool {
    let abilities = entry["capabilities"]
    let needed = [
      abilities?["image_input"], abilities?["thinking"]?["types"]?["adaptive"],
    ]
    // An ability that isn't listed is unknown, not missing.
    guard needed.allSatisfy({ $0?["supported"]?.boolValue != false }) else { return false }
    return !modelsWithoutToolset.contains { id.hasPrefix($0) }
  }

  /// The API doesn't list the toolset as an ability. Its page names the models that only know
  /// earlier versions of the tool; everything newer has it.
  private static let modelsWithoutToolset = [
    "claude-3", "claude-haiku-4", "claude-sonnet-4", "claude-opus-4-0", "claude-opus-4-1",
    "claude-opus-4-2", "claude-opus-4-5", "claude-opus-4-6", "claude-opus-4-7",
    "claude-mythos-preview",
  ]
}
