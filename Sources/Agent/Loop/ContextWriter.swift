import Foundation
import WingsuitCore

/// Writes the facts that go with each request. It may quote the screen, so providers mark all of it
/// as data. Nothing in here is an order.
struct ContextWriter: Sendable {
  var isTeaching = false
  var display: DisplayInfo?
  var displays: [DisplayInfo] = []
  var picture: PixelSize?
  var url: String?
  /// What Wingsuit wants the model to know since its last reply.
  var notes: [String] = []
  var marks: [Annotation] = []
  /// To say where the marks are, in the picture's pixels.
  var geometry: FrameGeometry?
  /// What earlier tasks have found behind the tabs of this app.
  var places: String?
  /// Other desktops, and the apps that have windows there.
  var elsewhere: String?
  /// The compact element list. Nil when the app offers none.
  var elements: String?

  func text() -> String {
    var lines: [String] = []
    if isTeaching {
      lines.append(
        "mode: teaching. Clicks, keys and typing are off. Drawing, speaking and looking work.")
    }
    if let display {
      var line = "display: \(display.index) of \(max(displays.count, 1))"
      if let picture { line += ", picture \(picture.width)x\(picture.height)" }
      let others = displays.filter { $0.id != display.id }
      if !others.isEmpty {
        line +=
          "; others: "
          + others.map { "\($0.index) \(Self.quoted($0.name, limit: 40))" }.joined(separator: ", ")
      }
      lines.append(line)
    }
    if let elsewhere { lines.append("not in the picture: \(elsewhere)") }
    if let url { lines.append("address: \(Self.quoted(url, limit: 200))") }
    if !marks.isEmpty {
      lines.append("drawn on screen (not in the picture; x,y is the centre): " + drawings())
    }
    if !notes.isEmpty { lines.append("since your last reply:") }
    lines += notes.map { "- \($0)" }
    if let places { lines.append(places) }
    if let elements, !elements.isEmpty {
      lines.append("elements (x,y is the centre):")
      lines.append(elements)
    }
    return lines.joined(separator: "\n")
  }

  /// Objects first, as one entry each, then single marks.
  private func drawings() -> String {
    func place(_ marks: [Annotation]) -> String {
      guard let geometry, var area = marks.first?.bounds else { return "" }
      for mark in marks.dropFirst() { area = area.union(mark.bounds) }
      return " " + Self.place(area, in: geometry)
    }
    var groups: [String] = []
    for mark in marks {
      if let group = mark.group, !groups.contains(group) { groups.append(group) }
    }
    let objects = groups.prefix(20).map { name in
      let parts = marks.filter { $0.group == name }
      return "\(Self.quoted(name, limit: 40)) group of \(parts.count)\(place(parts))"
    }
    let single = marks.filter { $0.group == nil }.prefix(20).map { mark in
      "\(mark.id.rawValue) \(mark.kind.rawValue)"
        + (mark.text.map { " \(Self.quoted($0, limit: 40))" } ?? "") + place([mark])
        + (mark.model.map(Self.details) ?? "")
    }
    return (objects + single).joined(separator: ", ")
  }

  private static func details(_ model: SpatialModel) -> String {
    let names = model.partNames.prefix(20).map { quoted($0, limit: 30) }.joined(separator: " ")
    return
      " turned \(Int(model.around.truncatingRemainder(dividingBy: 360).rounded())),\(Int(model.tilt.rounded()))"
      + (model.isSpinning ? " spinning" : "") + (names.isEmpty ? "" : " parts \(names)")
  }

  /// Text from the screen on one line in quotes, so it can't pose as a line of its own.
  static func quoted(_ text: String, limit: Int = 120) -> String {
    let line = text.unicodeScalars.map { scalar -> String in
      switch scalar {
      case "\"": "'"
      case "\\": "/"
      default:
        CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar)
          ? " " : String(scalar)
      }
    }.joined()
    let words = line.split(separator: " ").joined(separator: " ")
    return "\"" + (words.count > limit ? words.prefix(limit - 1) + "…" : words) + "\""
  }

  /// `812,44 60x22` in the picture's pixels, as the element list writes positions.
  static func place(_ rect: ScreenRect, in geometry: FrameGeometry) -> String {
    let image = geometry.imageRect(for: rect)
    return "\(Int((image.x0 + image.x1) / 2)),\(Int((image.y0 + image.y1) / 2)) "
      + "\(Int(image.width))x\(Int(image.height))"
  }
}
