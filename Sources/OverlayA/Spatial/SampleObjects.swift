import WingsuitCore

/// Objects for pictures and the demo.
public enum SampleObjects {
  /// Its body, cabin, roof, wheels, rims and lights can be repainted one by one.
  public static let car: SpatialModel = {
    let (tyre, chrome) = (AnnotationColor(parsing: "black"), AnnotationColor(parsing: "#D8DCE2"))
    var parts: [SpatialModel.Part] = [
      .init(
        .outline, name: "body", at: [0, 0.55, 0], size: [4.2, 0.75, 1.7], color: .markerRed,
        finish: .shiny,
        points: [
          [0, 0], [4.2, 0], [4.2, 0.5], [3.9, 0.62], [2.9, 0.75], [0.3, 0.75], [0, 0.6],
        ]),
      .init(
        .outline, name: "cabin", at: [-0.25, 1.2, 0], size: [2.3, 0.62, 1.45],
        color: AnnotationColor(parsing: "#22303F") ?? .inkWhite, finish: .shiny,
        points: [[0, 0], [2.3, 0], [1.6, 0.62], [0.4, 0.62]]),
      .init(
        .box, name: "roof", at: [-0.35, 1.53, 0], size: [1.25, 0.08, 1.48], color: .markerRed,
        finish: .shiny),
    ]
    for x in [-1.25, 1.25] {
      for z in [-0.8, 0.8] {
        parts.append(
          .init(
            .cylinder, name: "wheels", at: [x, 0.3, z], size: [0.8, 0.3, 0.8], degrees: [90, 0, 0],
            color: tyre ?? .inkWhite))
        parts.append(
          .init(
            .cylinder, name: "rims", at: [x, 0.3, z * 1.02], size: [0.45, 0.31, 0.45],
            degrees: [90, 0, 0], color: chrome ?? .inkWhite, finish: .metal))
      }
    }
    for z in [-0.55, 0.55] {
      parts.append(
        .init(
          .sphere, name: "lights", at: [2.08, 0.66, z], size: [0.12, 0.2, 0.3],
          color: .highlighterYellow, finish: .shiny))
    }
    return SpatialModel(parts: parts, around: -35, tilt: 18)
  }()
}
