import AppKit
import QuartzCore
import SwiftUI
import WingsuitCore

/// Every state of this module, for screenshots.
public enum OverlayAGallery {
  public static let scenes: [GalleryScene] =
    marks + text + colors + cursor + guidance + variants
}

// MARK: - Staging

/// A pointer the scene moves itself.
@MainActor
private final class StagedPointer: PointerWatching {
  var location: ScreenPoint?
  var onMove: ((ScreenPoint) -> Void)?
  func move(to point: ScreenPoint) {
    location = point
    onMove?(point)
  }
}

/// Time that stands still, to photograph the middle of a movement.
@MainActor
private final class FrozenTime: OverlayTime {
  let now = CACurrentMediaTime()
  func sleep(until time: Double) async { try? await Task.sleep(for: .seconds(3600)) }
}

@MainActor
private final class Staged {
  static var current: Staged?
  let overlay: InkOverlay
  let pointer = StagedPointer()
  let origin: ScreenPoint
  let display: DisplayInfo
  private let stage: any GalleryStage

  init(_ stage: any GalleryStage, options: DisplayOptions = .init(), frozen: Bool = false) {
    self.stage = stage
    origin = ScreenPoint(x: stage.region.minX, y: stage.region.minY)
    overlay = InkOverlay(
      time: frozen ? FrozenTime() : SystemTime(), pointer: pointer, showsWindows: true,
      options: { options })
    // The stage counts as a display of its own, so text keeps away from its edges.
    display = DisplayInfo(
      id: 9999, index: 1, name: "Stage", frame: stage.region, scale: stage.display.scale,
      isMain: false, refreshRate: 120)
    // The main display only lends its height, which places windows.
    var main = stage.display
    main.isMain = true
    main.frame = ScreenRect(x: 0, y: 0, width: 1, height: main.frame.height)
    overlay.configure(displays: [main, display])
    if let window = overlay.screens[display.id]?.window { stage.add(window) }
    Self.current = self
  }

  func point(_ x: Double, _ y: Double) -> ScreenPoint {
    ScreenPoint(x: origin.x + x, y: origin.y + y)
  }

  func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> ScreenRect {
    ScreenRect(x: origin.x + x, y: origin.y + y, width: width, height: height)
  }

  func mark(
    _ id: String, _ kind: AnnotationKind, _ geometry: Annotation.Geometry, _ text: String? = nil,
    _ color: AnnotationColor = .markerRed, on background: AnnotationColor? = nil
  ) -> Annotation {
    Annotation(
      id: AnnotationID(rawValue: id), kind: kind, geometry: geometry, text: text, color: color,
      background: background, displayID: display.id)
  }

  /// Stops every animation at `seconds` after the scene's start.
  func freeze(at seconds: Double) {
    guard let screen = overlay.screens[display.id] else { return }
    CATransaction.flush()
    for layer in [screen.ink, screen.cursor.root] {
      layer.speed = 0
      layer.timeOffset = overlay.time.now + seconds
    }
  }

  func addDismissPanel() {
    for panel in overlay.marks.compactMap(\.dismiss) where panel.isVisible { stage.add(panel) }
  }
}

/// A made-up window to point at.
private struct SampleApp: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 14) {
        ForEach(["File", "Edit", "View", "Share"], id: \.self) { Text($0) }
        Spacer()
        Text("Export…").padding(.horizontal, 12).padding(.vertical, 5)
          .background(.quaternary, in: .rect(cornerRadius: 6))
      }
      .padding(14)
      Divider()
      VStack(alignment: .leading, spacing: 12) {
        Text("Quarterly report").font(.title2.bold())
        Text("Revenue grew by 12 % compared with the last quarter, mostly in the north.")
        Text("The numbers for the south arrive on Friday and will be added below.")
        HStack {
          ForEach([90, 130, 70, 160, 120], id: \.self) { height in
            RoundedRectangle(cornerRadius: 4).fill(.blue.gradient.opacity(0.7))
              .frame(width: 34, height: height)
          }
        }
        .frame(height: 170, alignment: .bottom)
        HStack {
          Button("Cancel") {}
          Button("Send") {}.buttonStyle(.borderedProminent)
        }
      }
      .padding(20)
      Spacer(minLength: 0)
    }
    .frame(width: 640, height: 420, alignment: .topLeading)
    .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 12))
  }

  static let origin = CGPoint(x: 130, y: 70)
}

private struct Plain: View {
  var color: Color
  var body: some View { color.frame(width: 900, height: 560) }
}

@MainActor
private func everyKind(_ s: Staged) -> [Annotation] {
  [
    s.mark("circle", .circle, .rect(s.rect(60, 60, 130, 54))),
    s.mark("small", .circle, .rect(s.rect(250, 66, 34, 34))),
    s.mark("frame", .rect, .rect(s.rect(60, 180, 200, 110))),
    s.mark("arrow", .arrow, .line(from: s.point(420, 210), to: s.point(560, 90))),
    s.mark("short", .arrow, .line(from: s.point(330, 260), to: s.point(380, 285))),
    s.mark(
      "stroke", .stroke,
      .path([
        s.point(640, 60), s.point(690, 120), s.point(740, 60), s.point(790, 120), s.point(840, 60),
      ])),
    s.mark("underline", .underline, .rect(s.rect(60, 330, 260, 22))),
    s.mark("highlight", .highlight, .rect(s.rect(380, 330, 210, 22))),
    s.mark("one", .badge, .anchor(s.point(660, 190)), "1"),
    s.mark("two", .badge, .anchor(s.point(710, 190)), "2"),
    s.mark("twelve", .badge, .anchor(s.point(760, 190)), "12", .skySignal),
    s.mark("label", .text, .anchor(s.point(640, 250)), "Choose Export"),
    s.mark("note", .note, .anchor(s.point(60, 420)), "Click here first, then pick a folder"),
    s.mark(
      "yellow", .note, .anchor(s.point(480, 420)), "Yellow notes work too", .inkWhite,
      on: AnnotationColor(RGBAColor(hex: 0x0B1533))),
  ]
}

// MARK: - Scenes

private let marks: [GalleryScene] = [
  GalleryScene(id: "a-picture", settle: .milliseconds(1800)) { stage in
    let s = Staged(stage)
    var mark = s.mark("moon", .picture, .rect(s.rect(60, 40, 780, 500)))
    mark.group = "moon"
    mark.picture = SamplePicture.night
    s.overlay.add([mark])
    await s.overlay.waitUntilDrawn()
  },
  GalleryScene(id: "a-pencil", settle: .milliseconds(1500)) { stage in
    let s = Staged(stage)
    s.overlay.add([
      s.mark("one", .pencil, .anchor(s.point(60, 50)), "a) 2/5 = 0,4", .graphite),
      s.mark("two", .pencil, .anchor(s.point(60, 110)), "c) 4/25 + 9/25 = 13/25 = 0,52", .graphite),
      s.mark("mixed", .pencil, .anchor(s.point(60, 290)), "1 2/5 + 2 3/4 = 4 3/20", .graphite),
      s.mark(
        "power", .pencil, .anchor(s.point(60, 360)), "f(x) = x^2 + 3x^{10} - (x + 1)/(2x^2)",
        .graphite),
      s.mark("big", .pencil, .anchor(s.point(480, 330)), "1.250.000/4 = 312.500", .graphite),
      s.mark("small", .pencil, .anchor(s.point(480, 400)), "3 · 10^-6 m, r² · π", .graphite),
      s.mark("three", .pencil, .anchor(s.point(480, 60)), "0,225", .graphite),
      s.mark("four", .pencil, .anchor(s.point(480, 86)), "0,775", .graphite),
      s.mark(
        "five", .pencil, .anchor(s.point(60, 180)),
        "Die Aussage stimmt ungefähr, denn 22,5 % ist fast ein Viertel.", .graphite),
      // Placed too close on purpose, the way the model did it.
      s.mark("l1", .pencil, .anchor(s.point(660, 60)), "1 2/5 + 3/4", .graphite),
      s.mark("l2", .pencil, .anchor(s.point(660, 90)), "= 7/5 + 3/4", .graphite),
      s.mark("l3", .pencil, .anchor(s.point(660, 120)), "= 28/20 + 15/20", .graphite),
      s.mark("l4", .pencil, .anchor(s.point(660, 150)), "= 43/20 = 2 3/20", .graphite),
    ])
    await s.overlay.waitUntilDrawn()
  },
  GalleryScene(id: "a-3d", settle: .milliseconds(1200)) { stage in
    let s = Staged(stage)
    @MainActor func object(_ id: String, _ rect: ScreenRect, _ model: SpatialModel) -> Annotation {
      var mark = s.mark(id, .model, .rect(rect))
      mark.model = model
      return mark
    }
    s.overlay.add([
      object("car", s.rect(20, 40, 400, 400), SampleObjects.car),
      object("turned", s.rect(420, 20, 260, 260), SampleObjects.car),
      object("things", s.rect(440, 270, 260, 260), things),
    ])
    var turned = SampleObjects.car
    (turned.around, turned.tilt) = (150, 32)
    turned.paint(["body"], .skySignal)
    s.overlay.reshape(["turned": turned])
    for mark in s.overlay.marks { await mark.spatial?.waitUntilPainted() }
  },
  GalleryScene(id: "a-object", settle: .milliseconds(3200)) { stage in
    let easel = Staged(stage)
    easel.overlay.add(house(easel, "first", at: 40) + house(easel, "second", at: 330))
    await easel.overlay.waitUntilDrawn()
    let parts = easel.overlay.annotations.filter { $0.group == "second" }
    let area = parts.dropFirst().reduce(parts[0].bounds) { $0.union($1.bounds) }
    let step = DrawingTransform(around: area.center, scale: 1.25, degrees: 12, dx: 20, dy: -10)
    easel.overlay.transform(Dictionary(uniqueKeysWithValues: parts.map { ($0.id, step) }))
    easel.overlay.restyle(
      parts.filter { $0.id.rawValue.hasSuffix("roof") }.map(\.id), color: nil,
      background: AnnotationColor(parsing: "purple"))
  },
  GalleryScene(id: "a-marks-all", settle: .milliseconds(3000)) { stage in
    let s = Staged(stage)
    s.overlay.add(everyKind(s))
    await s.overlay.waitUntilDrawn()
  },
  GalleryScene(id: "a-marks-drawing", settle: .milliseconds(300)) { stage in
    let s = Staged(stage, frozen: true)
    s.overlay.add([
      s.mark("circle", .circle, .rect(s.rect(80, 80, 180, 80))),
      s.mark("frame", .rect, .rect(s.rect(340, 80, 260, 140))),
      s.mark("note", .note, .anchor(s.point(100, 320)), "Notes write themselves"),
    ])
    s.freeze(at: 0.72)
  },
  GalleryScene(id: "a-marks-erasing", settle: .milliseconds(300)) { stage in
    let s = Staged(stage, frozen: true)
    let mark = s.mark("circle", .circle, .rect(s.rect(300, 180, 260, 140)))
    s.overlay.add([mark])
    s.overlay.marks[0].layer?.erase(drawnFor: 10, start: s.overlay.time.now)
    s.freeze(at: 0.09)
  },
  GalleryScene(id: "a-lesson") { stage in
    let s = Staged(stage)
    stage.show(SampleApp(), at: SampleApp.origin)
    s.overlay.add([
      s.mark("export", .circle, .rect(s.rect(682, 82, 76, 28))),
      s.mark("way", .arrow, .line(from: s.point(560, 200), to: s.point(668, 118))),
      s.mark("say", .note, .anchor(s.point(420, 200)), "Click here, then choose PDF"),
      s.mark("title", .underline, .rect(s.rect(150, 138, 170, 24))),
      s.mark("south", .highlight, .rect(s.rect(150, 202, 190, 17))),
      s.mark("step", .badge, .anchor(s.point(298, 427)), "2"),
    ])
    await s.overlay.waitUntilDrawn()
  },
  GalleryScene(id: "a-hover") { stage in
    let s = Staged(stage)
    s.overlay.add([
      s.mark("circle", .circle, .rect(s.rect(300, 200, 200, 60))),
      s.mark("note", .note, .anchor(s.point(540, 330)), "Hover to remove"),
    ])
    await s.overlay.waitUntilDrawn()
    s.pointer.move(to: s.point(400, 230))
    s.addDismissPanel()
  },
]

private let text: [GalleryScene] = [
  GalleryScene(id: "a-notes", settle: .milliseconds(900)) { stage in
    let s = Staged(stage)
    s.overlay.add([
      s.mark(
        "long", .note, .anchor(s.point(40, 40)),
        "This is where the monthly numbers go. Paste them in the second column and leave the first one as it is."
      ),
      s.mark("short", .note, .anchor(s.point(500, 40)), "Then press Return"),
      s.mark("mixed", .note, .anchor(s.point(500, 110)), "Fertig? Dann „Exportieren“ 🎉"),
      s.mark(
        "paper", .note, .anchor(s.point(40, 220)), "Yellow paper, dark ink",
        AnnotationColor(RGBAColor(hex: 0x1C1C1E)), on: .highlighterYellow),
      s.mark(
        "clash", .note, .anchor(s.point(40, 290)), "Red on red stays readable", on: .markerRed),
      s.mark("lines", .note, .anchor(s.point(500, 200)), "First line\nSecond line\n\nAfter a gap"),
      s.mark("label", .text, .anchor(s.point(40, 370)), "A printed label"),
      s.mark(
        "chip", .text, .anchor(s.point(40, 420)), "Label on blue", .inkWhite, on: .skySignal),
    ])
    await s.overlay.waitUntilDrawn()
  },
  GalleryScene(id: "a-notes-edges", settle: .milliseconds(900)) { stage in
    let s = Staged(stage)
    s.overlay.add([
      s.mark("right", .note, .anchor(s.point(880, 100)), "Never past the right edge"),
      s.mark("bottom", .note, .anchor(s.point(300, 555)), "Nor below the screen"),
      s.mark("over", .note, .anchor(s.point(100, 240)), "Not on top of the circle"),
      s.mark("target", .circle, .rect(s.rect(90, 220, 200, 60))),
      s.mark("corner", .badge, .anchor(s.point(0, 0)), "7"),
    ])
    await s.overlay.waitUntilDrawn()
  },
]

@MainActor
private func inEveryColor(_ s: Staged) -> [Annotation] {
  let all: [AnnotationColor] =
    [
      .markerRed, .highlighterYellow, .inkWhite, .skySignal,
    ] + ["green", "orange", "purple", "black"].compactMap { AnnotationColor(parsing: $0) }
  return all.enumerated().flatMap { index, color -> [Annotation] in
    let (x, y) = (40 + Double(index % 4) * 215, 50 + Double(index / 4) * 250)
    return [
      s.mark("c\(index)", .circle, .rect(s.rect(x + 10, y, 90, 40)), nil, color),
      s.mark("n\(index)", .note, .anchor(s.point(x, y + 75)), "Easy to read", color),
      s.mark("b\(index)", .badge, .anchor(s.point(x + 150, y + 20)), "\(index + 1)", color),
      s.mark("t\(index)", .text, .anchor(s.point(x, y + 130)), "Label", color),
    ]
  }
}

private let colors: [GalleryScene] = [
  ("a-colors-on-white", Color.white), ("a-colors-on-black", .black),
  ("a-colors-on-red", Color(red: 1, green: 0.23, blue: 0.19)),
].map { id, color in
  GalleryScene(id: id, settle: .milliseconds(900)) { stage in
    let s = Staged(stage)
    stage.show(Plain(color: color), at: .zero)
    s.overlay.add(inEveryColor(s))
    await s.overlay.waitUntilDrawn()
  }
}

private let cursor: [GalleryScene] = [
  GalleryScene(id: "a-cursor-idle") { stage in
    let s = Staged(stage)
    stage.show(SampleApp(), at: SampleApp.origin)
    s.overlay.place(at: s.point(300, 300))
    s.overlay.setMode(.idle)
  },
  GalleryScene(id: "a-cursor-gliding", settle: .milliseconds(300)) { stage in
    let s = Staged(stage, frozen: true)
    stage.show(SampleApp(), at: SampleApp.origin)
    s.overlay.place(at: s.point(150, 440))
    s.overlay.setMode(.acting)
    Task { await s.overlay.glide(to: s.point(712, 92), over: .milliseconds(450)) }
    try? await Task.sleep(for: .milliseconds(60))
    s.freeze(at: 0.16)
  },
  GalleryScene(id: "a-cursor-click", settle: .milliseconds(300)) { stage in
    let s = Staged(stage, frozen: true)
    stage.show(SampleApp(), at: SampleApp.origin)
    s.overlay.place(at: s.point(250, 430))
    s.overlay.setMode(.acting)
    s.overlay.showClick(.left, count: 1)
    s.freeze(at: 0.1)
  },
  GalleryScene(id: "a-cursor-scroll", settle: .milliseconds(300)) { stage in
    let s = Staged(stage, frozen: true)
    stage.show(SampleApp(), at: SampleApp.origin)
    s.overlay.place(at: s.point(300, 300))
    s.overlay.setMode(.acting)
    s.overlay.showScroll(.down)
    s.freeze(at: 0.2)
  },
  GalleryScene(id: "a-cursor-typing") { stage in
    let s = Staged(stage)
    stage.show(SampleApp(), at: SampleApp.origin)
    s.overlay.place(at: s.point(300, 300))
    s.overlay.setMode(.acting)
    s.overlay.showTyping("Dear Anna, thank you for the")
  },
  GalleryScene(id: "a-cursor-user-driving") { stage in
    let s = Staged(stage)
    stage.show(SampleApp(), at: SampleApp.origin)
    s.pointer.location = s.point(520, 240)
    s.overlay.place(at: s.point(300, 300))
    s.overlay.setMode(.acting)
    s.overlay.setMode(.userDriving)
  },
]

private let guidance: [GalleryScene] = [
  GalleryScene(id: "a-review-target", settle: .milliseconds(1100)) { stage in
    let s = Staged(stage)
    stage.show(SampleApp(), at: SampleApp.origin)
    s.overlay.highlightReviewTarget(s.rect(224, 415, 55, 24))
  },
  GalleryScene(id: "a-caption") { stage in
    let s = Staged(stage)
    stage.show(SampleApp(), at: SampleApp.origin)
    s.overlay.add([s.mark("export", .circle, .rect(s.rect(682, 82, 76, 28)))])
    await s.overlay.waitUntilDrawn()
    s.overlay.showCaption(
      "**Export** saves a copy. Pick *PDF* if you only want to send it.",
      near: s.rect(682, 82, 76, 28))
  },
]

private let variants: [GalleryScene] = [
  ("a-increase-contrast", DisplayOptions(increaseContrast: true)),
  ("a-reduce-transparency", DisplayOptions(reduceTransparency: true)),
].map { id, options in
  GalleryScene(id: id, settle: .milliseconds(1200)) { stage in
    let s = Staged(stage, options: options)
    stage.show(SampleApp(), at: SampleApp.origin)
    s.overlay.add([
      s.mark("export", .circle, .rect(s.rect(682, 82, 76, 28))),
      s.mark("say", .note, .anchor(s.point(420, 200)), "Click here, then choose PDF"),
      s.mark("south", .highlight, .rect(s.rect(150, 202, 190, 17))),
      s.mark("step", .badge, .anchor(s.point(110, 210)), "2"),
    ])
    s.overlay.highlightReviewTarget(s.rect(224, 415, 55, 24))
    s.overlay.showCaption("Pick PDF if you only want to send it.", near: s.rect(682, 82, 76, 28))
    s.overlay.place(at: s.point(300, 330))
    s.overlay.setMode(.acting)
    s.overlay.showTyping("Dear Anna")
    s.pointer.move(to: s.point(700, 96))
    s.addDismissPanel()
    await s.overlay.waitUntilDrawn()
  }
}

/// A house of filled shapes: the same one twice, so the second can be moved, turned and repainted.
@MainActor
private func house(_ easel: Staged, _ name: String, at x: Double) -> [Annotation] {
  func part(
    _ id: String, _ points: [(Double, Double)], _ fill: String, isSmooth: Bool = false
  ) -> Annotation {
    var mark = easel.mark(
      "\(name)-\(id)", .shape, .path(points.map { easel.point(x + $0.0, 120 + $0.1) }), nil,
      AnnotationColor(parsing: "black") ?? .markerRed, on: AnnotationColor(parsing: fill))
    mark.group = name
    mark.isSmooth = isSmooth
    return mark
  }
  return [
    part("wall", [(0, 90), (200, 90), (200, 220), (0, 220)], "#F5DEB3"),
    part("roof", [(-20, 90), (100, 0), (220, 90)], "red"),
    part("door", [(80, 150), (120, 150), (120, 220), (80, 220)], "brown"),
    part("window", [(20, 115), (60, 115), (60, 150), (20, 150)], "blue"),
    part(
      "sun", [(230, -20), (252, -42), (274, -20), (252, 2)], "yellow", isSmooth: true),
  ]
}

/// Every other solid and finish.
private let things = SpatialModel(
  parts: [
    .init(.ring, at: [0, 0, 0], size: [3, 0.35, 3], color: .highlighterYellow, finish: .metal),
    .init(.sphere, at: [0, 0.7, 0], size: [1.5, 1.5, 1.5], color: .skySignal, finish: .glass),
    .init(.cone, at: [0, 2.2, 0], size: [1, 1.2, 1], color: .markerRed),
    .init(
      .pyramid, at: [-1.9, 0.5, 0], size: [1, 1, 1],
      color: AnnotationColor(parsing: "orange") ?? .inkWhite),
    .init(
      .capsule, at: [1.9, 0.7, 0], size: [0.6, 1.6, 0.6],
      color: AnnotationColor(parsing: "green") ?? .inkWhite, finish: .shiny),
    .init(.tube, at: [0, -0.8, 0], size: [1.4, 0.7, 1.4], color: .inkWhite),
  ])
