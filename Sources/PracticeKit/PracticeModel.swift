import CoreGraphics
import FixtureKit
import Foundation
import ImageIO
import WingsuitCore
import WingsuitMocks

/// Stands in for the model. It knows which steps a task takes, but not where anything is: like a real
/// model it gets only the text and pictures in the request, and has to notice when a step failed.
final class PracticeModel: Sendable {
  /// One control as the element list describes it.
  struct Control: Equatable {
    var id: String
    var role: String
    var label: String
    var value: String?
    var center: ImagePoint
    var width: Double
    var height: Double
    var isSelected: Bool

    /// `e12 CheckBox "Enabled" ="1" 812,44 60x22 focused`
    init?(line: Substring) {
      let pattern =
        /^(?<id>\S+) (?<role>\S+)(?: "(?<label>(?:[^"\\]|\\.)*)")?(?: ="(?<value>(?:[^"\\]|\\.)*)")?(?: placeholder "(?<hint>(?:[^"\\]|\\.)*)")? (?<x>-?\d+),(?<y>-?\d+) (?<width>\d+)x(?<height>\d+)(?<flags>.*)$/
      guard let match = line.firstMatch(of: pattern), let x = Double(match.x),
        let y = Double(match.y), let width = Double(match.width), let height = Double(match.height)
      else { return nil }
      func plain(_ text: Substring) -> String {
        String(text).replacingOccurrences(of: "\\\"", with: "\"")
      }
      (id, role) = (String(match.id), String(match.role))
      // An empty field shows its name as a placeholder.
      label = (match.label ?? match.hint).map(plain) ?? ""
      value = match.value.map(plain)
      center = ImagePoint(x: x, y: y)
      (self.width, self.height) = (width, height)
      isSelected = match.flags.contains("selected")
    }
  }

  /// Everything a model learns from one request.
  struct Look {
    var controls: [Control] = []
    var text = ""
    var results: [String] = []
    /// What the user said with this request.
    var words = ""
    var picture: EncodedImage?

    init(_ turn: UserTurn) {
      text = turn.content.compactMap { if case .context(let text) = $0 { text } else { nil } }
        .joined(separator: "\n")
      controls = text.split(separator: "\n").compactMap(Control.init(line:))
      results = turn.results.map(PracticeModel.text)
      words = turn.content.compactMap {
        if case .instruction(let text) = $0 { text } else { nil }
      }.joined(separator: "\n")
      picture =
        turn.content.compactMap {
          if case .image(let image, _) = $0 { image } else { nil }
        }.last ?? turn.results.lazy.compactMap(PracticeModel.image).last
      if ProcessInfo.processInfo.environment["WINGSUIT_PRACTICE_TRACE"] != nil {
        print("--- request\n\(results.map { "result: \($0)" }.joined(separator: "\n"))\n\(text)")
      }
    }

    func control(_ name: String) -> Control? { controls.first { PracticeModel.matches($0, name) } }

    func click(_ name: String) -> AgentAction? {
      control(name).map { .computer(.leftClick(at: $0.center, modifiers: [])) }
    }

    /// The number on the Count button.
    var count: Int? { control("count").flatMap { Int($0.label.dropFirst("Count ".count)) } }
  }

  private struct Progress: Sendable {
    var step = 0
    /// The step each call of the last reply belongs to.
    var sent: [Int] = []
    var waits = 0
  }

  private let steps: [FixtureTask.Step]
  private let progress = Locked(Progress())
  /// What the model couldn't find or was told no.
  let problems = Locked<[String]>([])

  init(_ task: FixtureTask) { steps = task.solution }

  func reply(to request: ModelRequest) -> MockTurn {
    guard case .user(let turn)? = request.conversation.items.last else { return .done("Nothing") }
    let look = Look(turn)
    let (text, controls, picture) = (look.text, look.controls, look.picture)
    return progress.update { progress in
      for (step, result) in zip(progress.sent, turn.results) {
        if result.result.isError {
          problems.update { $0.append("step \(step + 1): \(Self.text(result))") }
          progress.step = step
          break
        }
        progress.step = step + 1
      }
      if turn.results.contains(where: { Self.text($0).hasPrefix("Not accepted yet") }) {
        problems.update { $0.append("asked to look again") }
        // The picture was checked, and there's nothing left to do.
        progress.sent = []
        return .done()
      }
      // A step that was refused must not be tried another way.
      if turn.results.contains(where: { Self.text($0).localizedCaseInsensitiveContains("said no") })
      {
        return MockTurn(actions: [.taskDone(summary: "Stopped, because you said no.")])
      }
      progress.sent = []
      var actions: [AgentAction] = []
      var next = progress.step
      while next < steps.count {
        guard let calls = Self.calls(for: steps[next], controls, text, picture) else { break }
        actions += calls
        // Only the last call of a step completes it. An error in an earlier one repeats the step.
        progress.sent += calls.indices.map { $0 == calls.count - 1 ? next : next - 1 }
        next += 1
        // What comes next depends on what this one brings up.
        if Self.changesThePage(steps[next - 1]) { break }
      }
      if actions.isEmpty {
        guard next < steps.count else { return .done() }
        progress.waits += 1
        guard progress.waits < 25 else {
          problems.update { $0.append("step \(next + 1): not on screen") }
          return MockTurn(actions: [.taskDone(summary: "I couldn't find it.")])
        }
        progress.sent = [next - 1]
        return MockTurn(actions: [.computer(.wait(.milliseconds(200)))])
      }
      progress.waits = 0
      return MockTurn(actions: actions, delayBetweenCalls: .milliseconds(30))
    }
  }

  // MARK: Deciding

  /// Nil when what the step needs isn't on screen yet.
  private static func calls(
    for step: FixtureTask.Step, _ controls: [Control], _ text: String, _ picture: EncodedImage?
  ) -> [AgentAction]? {
    switch step {
    case .waitForPage:
      return controls.contains { $0.label == "Page 2" }
        ? [.computer(.mouseMove(to: ImagePoint(x: 640, y: 400)))] : nil
    case .waitForLoad:
      let isLoading = controls.contains { $0.label.contains("Loading") }
      return !isLoading && controls.contains { $0.label.hasPrefix("Count") }
        ? [.computer(.mouseMove(to: ImagePoint(x: 640, y: 400)))] : nil
    case .click("canvas"):
      guard let picture, let circle = blueCircle(in: picture) else { return nil }
      return [.computer(.leftClick(at: circle, modifiers: []))]
    case .click(let name):
      guard let control = controls.first(where: { matches($0, name) }) else { return nil }
      return [.computer(.leftClick(at: control.center, modifiers: []))]
    case .enter(let name, let value):
      guard let control = controls.first(where: { matches($0, name) }) else { return nil }
      // The first line of a larger text area, not its middle.
      let point =
        control.height > 40
        ? ImagePoint(
          x: control.center.x - control.width / 2 + 14, y: control.center.y - control.height / 2 + 9
        )
        : control.center
      return [.computer(.leftClick(at: point, modifiers: [])), .computer(.type(text: value))]
    }
  }

  private static func changesThePage(_ step: FixtureTask.Step) -> Bool {
    switch step {
    case .click(let name): ["mail", "shop", "controls", "load", "delete"].contains(name)
    case .enter(let name, _): name == "search"
    case .waitForLoad, .waitForPage: false
    }
  }

  static func matches(_ control: Control, _ name: String) -> Bool {
    let isField = ["TextField", "TextArea", "SearchField"].contains(control.role)
    return switch name {
    case "count": control.role == "Button" && control.label.hasPrefix("Count")
    case "toggle": control.role == "CheckBox" && control.label == "Enabled"
    case "text": isField && control.label == "Name"
    case "notes": isField && control.label == "Notes"
    case "message": isField && control.label == "Message"
    case "search": isField && control.label == "Search items"
    case "motion": control.role == "Button" && ["Animate", "Pause"].contains(control.label)
    case "open sheet": control.role == "Button" && control.label == "Open sheet"
    case "empty": control.role == "Button" && control.label == "Empty Trash"
    default:
      control.role == "Button"
        && control.label
          == (name.hasPrefix("row-") ? "Item \(name.dropFirst(4))" : name.capitalized)
    }
  }

  /// The drawing area has no accessible content, so the circle has to be seen.
  private static func blueCircle(in picture: EncodedImage) -> ImagePoint? {
    guard let source = CGImageSourceCreateWithData(picture.data as CFData, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { return nil }
    let (width, height) = (image.width, image.height)
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let isDrawn = pixels.withUnsafeMutableBytes { bytes in
      guard
        let context = CGContext(
          data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard isDrawn else { return nil }
    // Strongly coloured spots, and among them the roundest one of the right size.
    var isColoured = [Bool](repeating: false, count: width * height)
    for index in isColoured.indices {
      let (r, g, b) = (pixels[index * 4], pixels[index * 4 + 1], pixels[index * 4 + 2])
      isColoured[index] = Int(max(r, g, b)) - Int(min(r, g, b)) > 90
    }
    var best: (point: ImagePoint, error: Double)?
    var pending: [Int] = []
    for start in isColoured.indices where isColoured[start] {
      isColoured[start] = false
      pending = [start]
      var (count, minX, minY, maxX, maxY) = (0, width, height, 0, 0)
      while let pixel = pending.popLast() {
        let (x, y) = (pixel % width, pixel / width)
        count += 1
        (minX, maxX, minY, maxY) = (min(minX, x), max(maxX, x), min(minY, y), max(maxY, y))
        for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
          let (nextX, nextY) = (x + dx, y + dy)
          guard nextX >= 0, nextX < width, nextY >= 0, nextY < height else { continue }
          let near = nextY * width + nextX
          if isColoured[near] {
            isColoured[near] = false
            pending.append(near)
          }
        }
      }
      let (w, h) = (Double(maxX - minX + 1), Double(maxY - minY + 1))
      guard (14...40).contains(w), abs(w - h) <= 3 else { continue }
      let error = abs(Double(count) / (w * h) - .pi / 4)
      guard error < 0.12, error < best?.error ?? 1 else { continue }
      best = (ImagePoint(x: Double(minX) + w / 2, y: Double(minY) + h / 2), error)
    }
    return best?.point
  }

  // MARK: Reading results

  static func text(_ result: ToolResult) -> String {
    result.result.content.compactMap { if case .text(let text) = $0 { text } else { nil } }
      .joined(separator: " ")
  }

  static func image(_ result: ToolResult) -> EncodedImage? {
    result.result.content.lazy.compactMap { if case .image(let image) = $0 { image } else { nil } }
      .last
  }
}
