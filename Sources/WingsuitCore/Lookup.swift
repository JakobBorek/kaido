import Foundation

/// What somebody wants to see or hear, out of a sentence that was written down by ear. "Could you show me the latest clip by garden shit" is about
/// "garden shit", on YouTube: it's the name of a channel, and a name is only found when it's searched for.
public struct Lookup: Equatable, Sendable {
  public var words: String
  public var place: String
  /// Whoever says "by the creator …" or "the song …" says a name next, however odd it reads. Nobody looks for something with a swear word in it, so that's
  /// a name as well.
  public var isAName: Bool

  /// Nil when it isn't about finding or playing something.
  public init?(_ text: String, page: String? = nil) {
    let plain = " " + text.lowercased().replacing("’", with: "'") + " "
    let has = { (words: [String]) in
      words.contains { plain.range(of: "\\b\($0)\\b", options: .regularExpression) != nil }
    }
    let isOnYouTube = page?.contains("youtube.") == true
    let isVideo = isOnYouTube || has(Self.videos)
    let isSong = has(Self.songs)
    guard isVideo || isSong || has(Self.asks) else { return nil }
    place = isVideo && !(isSong && !isOnYouTube) ? "YouTube" : isSong ? "Spotify" : "Google"
    var rest = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    var before = ""
    while rest != before {
      before = rest
      for pattern in Self.around {
        if let range = rest.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
          rest.removeSubrange(range)
          rest = rest.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        }
      }
    }
    guard rest.count > 1, rest.split(separator: " ").count <= 9 else { return nil }
    words = rest
    let parts = rest.lowercased().split { !$0.isLetter }.map(String.init)
    isAName =
      has([
        "creator", "creators", "channel", "youtuber", "singer", "artist", "band", "called", "named",
        "kanal", "sänger", "sängerin", "namens",
      ])
      || has(["(?:song|track|video|videos|clip|clips|vlog|vlogs|album|music|lied) (?:by|from|von)"])
      || parts.contains { Self.swearing.contains($0) }
  }

  /// "garden" and "newest garden video" are only a part of "garden shit".
  public func isMore(than asked: String) -> Bool {
    func plain(_ text: String) -> [String] {
      text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    let part = plain(asked).filter { !Self.about.contains($0) }
    let all = plain(words)
    return !part.isEmpty && part.count < all.count && part.allSatisfy(all.contains)
  }
  private static let about: Set = [
    "newest", "latest", "new", "last", "video", "videos", "clip", "clips", "channel", "creator",
    "youtube", "song", "songs", "music", "by", "the", "a", "from", "of", "on", "neueste",
    "neuestes",
    "kanal", "von", "lied",
  ]

  private static let swearing: Set = [
    "shit", "shi", "fuck", "fucking", "ass", "bitch", "damn", "crap", "dick", "scheiß", "scheiße",
  ]
  private static let videos = [
    "youtube", "video", "videos", "channel", "creator", "creators", "youtuber", "vlog", "vlogs",
    "clip", "episode", "kanal", "tiktok",
  ]
  private static let songs = [
    "song", "songs", "music", "spotify", "singer", "album", "playlist", "track", "lied", "musik",
    "sänger", "sängerin", "band",
  ]
  private static let asks = [
    "search", "find", "look up", "look for", "pull up", "play", "show me", "watch", "listen to",
    "google", "such", "suche", "finde", "spiel", "spiele", "zeig mir",
  ]
  /// What belongs to the asking and not to the name.
  private static let around = [
    "^(?:hey |hi |ok(?:ay)?,? |so,? |um+,? |uh+,? |no+,? |yes,? |yeah,? |and |then |but |please |just |actually,? |kaido,? |kato,? |well,? |now |not |i said |i mean(?:t)? |it's |its |the name is |also )+",
    "^(?:can|could|would|will) you (?:please |just )*",
    "^(?:i want you to|i want to|i need you to|i'd like to|i'd like you to|let's|let me) ",
    "^(?:go|head) (?:on|to|onto|over to) (?:you ?tube|spotify|google)(?: and| then|,)* ",
    "^open (?:up )?(?:you ?tube|spotify|google)(?: and| then|,)* ",
    "^(?:search(?: up| for)?|look(?: up| for)|find(?: me)?|pull up|bring up|show(?: me)?|play(?: me)?|open(?: up)?|watch|listen to|put on|google|get(?: me)?|go to|click on|such(?:e)?(?: nach)?|finde|spiel(?:e)?|zeig(?:e)?(?: mir)?|öffne) ",
    "^(?:the pull up|the search up) ",
    "^(?:the |a |an |some |that |this |any |his |her |their |das |die |den |ein |eine )+(?=(?:new|latest|last|most|video|channel|creator|song|track|clip|vlog|episode|singer|artist|youtuber|neue|letzte|kanal|lied))",
    "^(?:newest|latest|new|last|most recent|recent|neueste[nrs]?|neue[nrs]?|letzte[nrs]?) (?:um+ |uh+ )?",
    "^(?:um+|uh+|ähm?) ",
    "^(?:video|videos|channel|song|songs|track|clip|vlog|vlogs|episode|album|music|kanal|lied|musik)s? (?:by|from|of|called|named|with|von|vom|namens) ",
    "^(?:the |a )?(?:song|track|video|clip|vlog) (?!(?:by|from|of|called|named)\\b)(?=\\S)",
    "^(?:the |a |den |der |die )?(?:creator|channel|youtuber|singer|artist|band|guy|sänger(?:in)?) (?:called |named |is |namens )?",
    "^(?:creator|channel|youtuber|name|called|named|von) ",
    " (?:on|in|from|auf|bei) (?:the )?(?:search bar(?: of| on| in)? ?)?(?:you ?tube|spotify|google|the web|the internet)$",
    " in the search ?bar$", "^(?:the )?search ?bar ",
    " (?:is|was|ist) the (?:name|creator|channel|singer|artist|song)(?: of .*)?$",
    " (?:please|bitte|now|for me|right now|again|bro|dude|thanks)$",
    " (?:videos?|clips?|channel|vlogs?|episodes?|songs?|tracks?|kanal)$",
  ]
}
