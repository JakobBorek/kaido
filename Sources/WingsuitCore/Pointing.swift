import Foundation

/// What somebody means by "that one": where their own mouse was when they said it, and what's there.
public struct Pointing: Sendable, Hashable {
  public var point: ScreenPoint
  /// The control under the mouse, or whatever else is there.
  public var element: AXElement?
  /// The text they've selected.
  public var selection: String?

  public init(point: ScreenPoint, element: AXElement? = nil, selection: String? = nil) {
    (self.point, self.element, self.selection) = (point, element, selection)
  }

  /// "Click on that one", "what's this?", "translate the selected text". Not "tell Anna that I'm late".
  public static func isMeant(by text: String) -> Bool {
    let words = plain(text)
    return patterns.contains { words.contains($0) }
  }

  /// "Click on that one" and nothing more: whatever is under the mouse is pressed, and nobody has to think about it.
  public static func asksForAClick(_ text: String) -> Bool {
    var words = plain(text)
    while let start = words.prefixMatch(of: courtesies), start.range.upperBound > words.startIndex {
      words.removeSubrange(start.range)
    }
    return words.wholeMatch(of: click) != nil
  }

  private static func plain(_ text: String) -> String {
    text.lowercased().replacing("’", with: "'").map {
      $0.isLetter || $0.isNumber || $0 == "'" ? String($0) : ".,;:!?\n".contains($0) ? " . " : " "
    }.joined().split(separator: " ").joined(separator: " ")
  }

  private nonisolated(unsafe) static let courtesies =
    #/(?:\.|hey|hi|okay|ok|so|now|please|just|kaido|kido|can you|could you|would you|will you|bitte|kannst du|könntest du|mal|jetzt)(?: |$)/#
  private nonisolated(unsafe) static let click =
    #/(?:left )?(?:click|press|tap|push|hit|klick|klicke|drück|drücke|tipp|tippe)(?: (?:on|right|auf|an))*(?: (?:this|that|it|here|there|these|those|das|dies|dieses|diesen|diese|den|die|hier|dort|da|darauf|drauf|es))+(?: (?:one|ones|thing|button|link|icon|there|here|hier|da|dort|an|drauf|knopf|ding|please|for me|bitte|now|mal|\.))*/#
  private nonisolated(unsafe) static let patterns = [
    #/(?:^| )(?:this|that|these|those) (?:one|ones|button|link|icon|thing|things|stuff|file|files|folder|picture|image|photo|text|word|words|sentence|paragraph|part|line|window|tab|field|box|song|video|message|mail|email|entry|row|item|title|number|page|section|app|website|site|code|error)(?: |$)/#,
    // "Delete this", "what's this?", "make it like this here"
    #/(?:^| )(?:this|these)(?: |$)/#,
    // At the end of what they say, "that" is a thing: "click that", "what does that mean?"
    #/(?:^| )(?:that|those)(?: (?:do|does|mean|for|here|there|please|now|away|up|down|out|off|bigger|smaller|instead))*(?: \.|$)/#,
    #/(?:^| )(?:here|over there|right there|up there|down there|where my (?:mouse|cursor|pointer) is|under my (?:mouse|cursor|pointer))(?: |$)/#,
    #/(?:^| )(?:click|press|tap|open|delete|remove|copy|move|select|read|translate|summari[sz]e|explain|rename|close|fix)(?: on)? it(?: |$)/#,
    #/(?:^| )(?:selected|highlighted|marked|selection|markierte[nrs]?|ausgewählte[nrs]?|markierung)(?: |$)/#,
    #/(?:^| )(?:das|dies|diese[nrsm]?|den|die|dem) (?:hier|da|dort)(?: |$)/#,
    #/(?:^| )(?:dies|diese[nrsm]?|hier|dort|darauf|drauf|dahin|hierhin)(?: |$)/#,
    #/(?:^| )(?:klick|klicke|drück|drücke|öffne|lösche|kopiere|übersetze|erkläre|lies) (?:auf )?(?:das|es|den|die)(?: (?:an|vor|bitte|mal))*(?: \.|$)/#,
  ]
}

/// Knows where the user points. Implemented in `Perception`.
public protocol PointerReading: Sendable {
  func pointing() async -> Pointing?
}

/// Where there's nobody with a mouse, as in most tests.
public struct NoPointer: PointerReading {
  public init() {}
  public func pointing() async -> Pointing? { nil }
}
