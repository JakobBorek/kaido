import WingsuitCore

/// Runs commands with no model at all: a table lookup, then a key press or a system call.
public final class InstantCommands: InstantHandling {
  private let grammar: InstantGrammar
  private let catalog: any AppCataloging
  private let actuator: (any Actuating)?
  private let sound: any SoundOutput
  private let media: any MediaControlling
  private let moves: any DirectMoving
  private let clearDrawings: @Sendable () async -> Void

  /// Before the review gate is attached, keep the prototype entirely disconnected
  /// from event injection. New commands default to unavailable in this mode.
  public convenience init(previewCatalog catalog: any AppCataloging) {
    self.init(
      catalog: catalog, actuator: nil, sound: SystemSoundOutput(), media: SystemMedia(),
      clearDrawings: {})
  }

  /// `clearDrawings` removes the marks on screen, which belong to the overlay.
  public convenience init(
    catalog: any AppCataloging, actuator: any Actuating, moves: any DirectMoving = NoDirectMoves(),
    screen: @escaping @Sendable () -> AXSnapshot? = { nil },
    clearDrawings: @escaping @Sendable () async -> Void
  ) {
    self.init(
      catalog: catalog, actuator: actuator, sound: SystemSoundOutput(), media: SystemMedia(),
      moves: moves, screen: screen, clearDrawings: clearDrawings)
  }

  init(
    catalog: any AppCataloging, actuator: (any Actuating)?, sound: any SoundOutput,
    media: any MediaControlling, moves: any DirectMoving = NoDirectMoves(),
    screen: @escaping @Sendable () -> AXSnapshot? = { nil },
    clearDrawings: @escaping @Sendable () async -> Void
  ) {
    grammar = InstantGrammar(
      resolve: { catalog.resolve($0) }, canSeek: { media.canSeek }, screen: screen)
    self.catalog = catalog
    self.actuator = actuator
    self.sound = sound
    self.media = media
    self.moves = moves
    self.clearDrawings = clearDrawings
  }

  public func parse(_ text: String) -> InstantParse? { grammar.parse(text) }

  public func guess(_ text: String) -> DirectMove? { grammar.guess(text) }

  public func execute(_ command: InstantCommand) async throws {
    if actuator == nil {
      switch command {
      case .openApp, .volumeUp, .volumeDown, .setVolume, .changeVolume, .mute, .unmute, .playPause,
        .media:
        break
      default:
        throw ActuationError.failed(
          "This command needs the full safety checks. It’s unavailable in the preview.")
      }
    }
    if let chord = command.shortcutChord { return try await press(chord) }
    switch command {
    case .openApp(let app): try await catalog.open(app)
    case .quitApp(let app): try await catalog.quit(app)
    case .quitAll(let kept): _ = await catalog.quitAll(except: kept)
    case .scroll(let direction, let pages):
      let clicks = max(1, Int((pages * Self.clicksPerPage).rounded()))
      try await perform(.scroll(direction, amount: clicks, at: nil, modifiers: []))
    case .find(let text):
      try await press("super+f")
      // The find field needs a moment to take the focus.
      try await Task.sleep(for: .milliseconds(120))
      try await perform(.type(text))
    case .volumeUp: try sound.changeVolume(by: Self.volumeStep)
    case .volumeDown: try sound.changeVolume(by: -Self.volumeStep)
    case .changeVolume(let points): try sound.changeVolume(by: Float(points) / 100)
    case .setVolume(let percent): try sound.setVolume(to: Float(percent) / 100)
    case .mute: try sound.setMuted(true)
    case .unmute: try sound.setMuted(false)
    case .playPause: try await media.run(.playPause)
    case .media(let command): try await media.run(command)
    case .direct(let move): _ = try await moves.run(move)
    case .type(let text): try await perform(.type(text))
    case .clearDrawings: await clearDrawings()
    default: throw ActuationError.failed("Unknown instant command.")
    }
  }

  private func press(_ chord: String) async throws {
    try await perform(.key(chord: chord, count: 1))
  }

  private func perform(_ action: InputAction) async throws {
    guard let actuator else { throw ActuationError.notPermitted }
    _ = try await actuator.perform(action, speed: .fast)
  }

  private static let clicksPerPage = 10.0
  /// Nearly two presses of the volume key, so it can be heard.
  private static let volumeStep: Float = 0.1
}
