import WingsuitCore

/// "Draw a red circle on the screen", "zeichne einen großen Pfeil nach oben": one simple shape and nothing that would need a thought. "A circle around the
/// Save button" does.
enum SketchGrammar {
  /// "A circle and a square": side by side, unless they say where.
  static func sketches(_ texts: [String]) -> [Sketch]? {
    guard let verb = texts.first else { return nil }
    let parts = texts.dropFirst().split { ["and", "und", "plus"].contains($0) }
    guard (1...5).contains(parts.count) else { return nil }
    var all = parts.compactMap { sketch([verb] + $0) }
    guard all.count == parts.count else { return nil }
    if all.count > 1, all.allSatisfy({ $0.x == 0.5 && $0.y == 0.5 }) {
      for index in all.indices {
        all[index].x = 0.1 + 0.8 * Double(index) / Double(all.count - 1)
        all[index].size *= min(1, 2.2 / Double(all.count))
      }
    }
    return all
  }

  private static func sketch(_ texts: [String]) -> Sketch? {
    guard (2...14).contains(texts.count),
      ["draw", "sketch", "paint", "zeichne", "zeichnen", "male", "mal", "skizziere"].contains(
        texts[0])
    else { return nil }
    var shapes: [Sketch.Shape] = []
    var sketch = Sketch(.circle)
    var (x, y, isAimed) = (0.5, 0.5, false)
    for (index, word) in texts.enumerated().dropFirst() {
      if let shape = Self.shapes[word] {
        // "A check mark", "a smiley face" and "a straight line" are one thing.
        if shapes.last != shape { shapes.append(shape) }
      } else if let color = colors[word] {
        sketch.color = color
      } else if let size = sizes[word] {
        sketch.size = size
      } else if let (dx, dy) = sides[word] {
        // "To the right" and "nach oben" say where an arrow points, "on the right" where it stands.
        let before = texts[..<index].last { !["the", "die", "den", "der"].contains($0) }
        if shapes.last == .arrow,
          ["to", "pointing", "nach", "points", "arrow", "pfeil"].contains(before)
        {
          (sketch.angle, isAimed) = (dx == 0 ? dy * 90 : dx > 0 ? 0 : 180, true)
        } else {
          if dx != 0 { x = dx > 0 ? 1 : 0 }
          if dy != 0 { y = dy > 0 ? 1 : 0 }
        }
      } else if !small.contains(word) {
        return nil
      }
    }
    guard shapes.count == 1, isAimed || !texts.contains("pointing") else { return nil }
    return Sketch(
      shapes[0], color: sketch.color, x: x, y: y, size: sketch.size, angle: sketch.angle)
  }

  private static let shapes: [String: Sketch.Shape] = [
    "circle": .circle, "ring": .circle, "kreis": .circle, "square": .square, "quadrat": .square,
    "rectangle": .rectangle, "box": .rectangle, "rechteck": .rectangle, "kasten": .rectangle,
    "triangle": .triangle, "dreieck": .triangle, "line": .line, "linie": .line, "strich": .line,
    "arrow": .arrow, "pfeil": .arrow, "heart": .heart, "herz": .heart, "star": .star,
    "stern": .star, "cross": .cross, "x": .cross, "kreuz": .cross, "check": .check,
    "checkmark": .check, "tick": .check, "haken": .check, "smiley": .smiley, "smilie": .smiley,
  ]
  private static let colors = [
    "red": "red", "blue": "blue", "green": "green", "yellow": "yellow", "white": "white",
    "black": "black", "orange": "orange", "purple": "purple", "violet": "purple", "pink": "pink",
    "teal": "teal", "cyan": "cyan", "turquoise": "turquoise", "gray": "gray", "grey": "gray",
    "brown": "brown", "rot": "red", "roten": "red", "rote": "red", "rotes": "red",
    "blau": "blue", "blauen": "blue", "blaue": "blue", "blaues": "blue", "grun": "green",
    "grunen": "green", "grune": "green", "grunes": "green", "gelb": "yellow",
    "gelben": "yellow", "gelbe": "yellow", "gelbes": "yellow", "weissen": "white",
    "weiss": "white", "weisse": "white", "weisses": "white", "schwarzen": "black",
    "schwarz": "black", "schwarze": "black", "schwarzes": "black", "lila": "purple",
    "rosa": "pink", "braunen": "brown", "grauen": "gray", "graues": "gray", "graue": "gray",
  ]
  private static let sizes = [
    "small": 0.45, "little": 0.45, "tiny": 0.25, "big": 1.6, "large": 1.6, "huge": 2.2,
    "giant": 2.2, "kleinen": 0.45, "kleines": 0.45, "kleine": 0.45, "winzigen": 0.25,
    "grossen": 1.6, "grosses": 1.6, "grosse": 1.6, "riesigen": 2.2, "riesiges": 2.2,
    "riesige": 2.2,
  ]
  private static let sides: [String: (Double, Double)] = [
    "top": (0, -1), "upper": (0, -1), "up": (0, -1), "oben": (0, -1), "upwards": (0, -1),
    "bottom": (0, 1), "lower": (0, 1), "down": (0, 1), "unten": (0, 1), "downwards": (0, 1),
    "left": (-1, 0), "links": (-1, 0), "right": (1, 0), "rechts": (1, 0),
  ]
  private static let small: Set = [
    "me", "a", "an", "one", "the", "my", "on", "onto", "to", "in", "into", "at", "of", "please",
    "screen", "desktop", "page", "display", "here", "just", "mark", "face", "straight", "corner",
    "side", "middle", "center", "centre", "pointing", "that", "points", "simple", "mir", "ein",
    "eine", "einen", "auf", "den", "die", "das", "dem", "der", "im", "bildschirm", "bitte", "mal",
    "ecke", "seite", "mitte", "nach", "schreibtisch", "zur", "zum", "with", "color", "colour",
    "ink", "now", "hin", "there",
  ]
}
