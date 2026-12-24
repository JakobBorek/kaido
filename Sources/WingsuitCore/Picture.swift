import Foundation

/// A drawing the model has made up itself, as SVG: any shape, colour gradients, light and shadow, lettering.
public struct PictureRequest: Sendable, Hashable {
  public var name: String
  public var svg: String
  /// Where it goes, in image pixels. Nil keeps the place it has, or the middle for a new one.
  public var rect: ImageRect?
  /// Goes on top of what the picture has so far instead of replacing it.
  public var isAddition: Bool

  public init(name: String, svg: String, rect: ImageRect? = nil, isAddition: Bool = false) {
    self.name = name
    self.svg = svg
    self.rect = rect
    self.isAddition = isAddition
  }

  /// What's wrong with it, phrased for the model. Drawings are only shapes: they load nothing, run nothing
  /// and refer to nothing outside themselves.
  public var problem: String? {
    guard svg.utf8.count <= 300_000 else { return "is too long: 300 KB at most" }
    guard svg.range(of: "<svg", options: .caseInsensitive) != nil,
      svg.range(of: "</svg>", options: .caseInsensitive) != nil
    else { return "must be one complete <svg>…</svg>" }
    guard svg.range(of: "viewBox", options: .caseInsensitive) != nil else {
      return "needs a viewBox"
    }
    let foreign =
      #"<!(?:DOCTYPE|ENTITY)|<\?xml-stylesheet|<(?:script|foreignObject|image|iframe|style[^>]*>[^<]*@import)|\bon\w+\s*=|(?:href|src)\s*=\s*["']\s*(?!#)|url\(\s*["']?\s*(?!#)"#
    if svg.range(of: foreign, options: [.regularExpression, .caseInsensitive]) != nil {
      return
        "may only contain shapes, gradients, filters and text, and refer only to its own parts (#name)"
    }
    return nil
  }
}
