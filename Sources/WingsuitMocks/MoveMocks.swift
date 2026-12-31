import WingsuitCore

/// Writes down which direct moves were made, and answers as told.
public final class MockDirectMoves: DirectMoving {
  public let made = Locked<[DirectMove]>([])
  public let answer: Locked<Result<DirectMoveResult, DirectMoveError>>
  /// The menus of the app in front.
  public let menus: Locked<[[String]]>
  public let around: Locked<Elsewhere>

  public init(
    _ answer: Result<DirectMoveResult, DirectMoveError> = .success(DirectMoveResult("Done.")),
    menus: [[String]] = [], elsewhere: Elsewhere = Elsewhere()
  ) {
    (self.answer, self.menus, around) = (Locked(answer), Locked(menus), Locked(elsewhere))
  }

  public func run(_ move: DirectMove) async throws -> DirectMoveResult {
    made.update { $0.append(move) }
    return try answer.value.get()
  }

  public func command(named name: String, app: String?) async throws -> [String] {
    func plain(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
    let wanted = plain(name.split(separator: ">").last.map(String.init) ?? name)
    guard let path = menus.value.first(where: { plain($0.last ?? "") == wanted }) else {
      throw DirectMoveError.notFound(name, near: menus.value.compactMap(\.last))
    }
    return path
  }

  /// What the card says when something goes away.
  public let words = Locked<String?>(nil)
  public func describe(_ move: DirectMove) async -> String? { words.value }

  public func elsewhere() async -> Elsewhere { around.value }

  /// The app that plays music, by its bundle ID.
  public let player = Locked<String?>(nil)
  public func app(for move: DirectMove) -> String? {
    guard case .play(_, let app) = move, app == nil || app == "Spotify" else { return nil }
    return player.value
  }
  public var websites: [String] { ["youtube", "youtube music", "google", "google docs"] }
}
