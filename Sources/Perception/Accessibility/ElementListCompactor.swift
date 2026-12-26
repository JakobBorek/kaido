import Foundation
import WingsuitCore

/// Turns the tree into the short list the model reads. See `AXCompacting` for the format.
public struct ElementListCompactor: AXCompacting {
  public init() {}

  private struct Line {
    var text: String
    var priority: Priority
    var area: Double
    var cost: Int { text.count / 4 + 1 }
  }

  /// Lower goes first when there isn't room for everything.
  private enum Priority: Int, Comparable {
    case plainContainer, distantText, other, control
    static func < (lhs: Priority, rhs: Priority) -> Bool { lhs.rawValue < rhs.rawValue }
  }

  public func compact(
    _ snapshot: AXSnapshot, geometry: FrameGeometry, options: AXCompactOptions
  ) -> String {
    let limit = options.maxLabelLength
    var header = "app: \(Self.clean(snapshot.app.name, limit: limit))"
    if let title = snapshot.windowTitle, !title.isEmpty {
      header += " · window: \(Self.quoted(title, limit: limit))"
    }
    if let url = snapshot.url, !url.isEmpty { header += " · url: \(Self.quoted(url, limit: 200))" }

    let visible = snapshot.elements.filter { geometry.region.contains($0.frame.center) }
    let controls = visible.filter { $0.isPressable || $0.isEditable }.map { $0.frame.insetBy(-24) }
    let lines = visible.map { element in
      let isText = element.role == "StaticText" || element.role == "Heading"
      return Line(
        text: line(for: element, geometry, isText ? options.maxTextLength : limit),
        priority: priority(of: element, controls: controls), area: element.frame.area)
    }

    let budget = options.maxTokens - header.count / 4 - 8
    var total = lines.reduce(0) { $0 + $1.cost }
    var dropped: Set<Int> = []
    if total > budget {
      let order = lines.indices.sorted { a, b in
        (lines[a].priority.rawValue, lines[a].area, -a)
          < (lines[b].priority.rawValue, lines[b].area, -b)
      }
      for index in order where total > budget {
        dropped.insert(index)
        total -= lines[index].cost
      }
    }
    let kept = lines.indices.filter { !dropped.contains($0) }.map { lines[$0].text }
    let more = dropped.isEmpty ? [] : ["… \(dropped.count) more"]
    return ([header] + kept + more).joined(separator: "\n")
  }

  private func priority(of element: AXElement, controls: [ScreenRect]) -> Priority {
    if element.isPressable || element.isEditable || element.isSecure || element.isFocused {
      return .control
    }
    if element.label.isEmpty, element.value == nil,
      AXElement.containerRoles.contains(element.role)
    {
      return .plainContainer
    }
    if element.role == "StaticText",
      !controls.contains(where: { $0.contains(element.frame.center) })
    {
      return .distantText
    }
    return .other
  }

  private func line(
    for element: AXElement, _ geometry: FrameGeometry, _ limit: Int
  ) -> String {
    let center = geometry.imagePoint(for: element.frame.center)
    let width = element.frame.width / geometry.pointsPerPixelX
    let height = element.frame.height / geometry.pointsPerPixelY
    var parts = ["\(element.id)", Self.clean(element.role, limit: 40)]
    // Many fields are named by nothing but the hint they show while they're empty. Filled in, "Berlin" alone wouldn't say whether it's
    // where the journey begins or where it ends.
    let name = element.label.isEmpty && element.value != nil ? element.placeholder : element.label
    if let name, !name.isEmpty { parts.append(Self.quoted(name, limit: limit)) }
    if let value = element.value {
      parts.append("=\(Self.quoted(value, limit: limit))")
    } else if let placeholder = element.placeholder, element.label.isEmpty {
      parts.append("placeholder \(Self.quoted(placeholder, limit: limit))")
    }
    parts.append("\(Self.whole(center.x)),\(Self.whole(center.y))")
    parts.append("\(Self.whole(width))x\(Self.whole(height))")
    if element.isFocused { parts.append("focused") }
    if element.isSelected { parts.append("selected") }
    if !element.isEnabled { parts.append("disabled") }
    if element.isSecure { parts.append("secure") }
    return parts.joined(separator: " ")
  }

  private static func whole(_ value: Double) -> Int { Int(value.rounded()) }

  static func quoted(_ text: String, limit: Int) -> String {
    let escaped = clean(text, limit: limit).replacing("\\", with: "\\\\").replacing(
      "\"", with: "\\\"")
    return "\"\(escaped)\""
  }

  /// One line of visible characters. Text on screen must not be able to start a new line, hide
  /// something or change the reading direction of what follows.
  static func clean(_ text: String, limit: Int) -> String {
    var result = ""
    var isGap = false
    for scalar in text.unicodeScalars {
      if scalar.properties.isWhitespace || scalar == "\u{0085}" {
        isGap = !result.isEmpty
        continue
      }
      switch scalar.properties.generalCategory {
      case .control, .format, .privateUse, .surrogate, .unassigned, .lineSeparator,
        .paragraphSeparator:
        // Emoji are joined with a format character, and Arabic and Persian need the non-joiner.
        guard scalar == "\u{200D}" || scalar == "\u{200C}" else { continue }
      default: break
      }
      if isGap { result.append(" ") }
      isGap = false
      result.unicodeScalars.append(scalar)
      if result.count > limit { return result.prefix(max(1, limit - 1)) + "…" }
    }
    return result
  }
}
