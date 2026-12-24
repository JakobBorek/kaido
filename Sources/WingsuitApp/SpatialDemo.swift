import Darwin
import Foundation
import OverlayA
import Perception
import WingsuitCore

/// A car in the middle of the screen, changed in place the way a task would do it.
@MainActor
enum SpatialDemo {
  static let flag = "--show-3d"

  static func run() async {
    let displays = DisplayManager().displays()
    guard let screen = displays.first(where: \.isMain) ?? displays.first else {
      print("No display found.")
      return
    }
    let overlay = InkOverlay()
    overlay.configure(displays: displays)
    let (middle, side) = (screen.frame.center, min(screen.frame.width, screen.frame.height) * 0.5)
    var mark = Annotation(
      id: "car", kind: .model,
      geometry: .rect(
        ScreenRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side)),
      displayID: screen.id)
    var car = SampleObjects.car
    mark.model = car
    print("A car in 3D")
    overlay.add([mark])
    await rest(2.5)

    print("Turn it around")
    car.around += 180
    overlay.reshape(["car": car])
    await rest(1.6)

    print("Make the body blue")
    car.paint(["body"], .skySignal)
    overlay.reshape(["car": car])
    await rest(1.4)

    print("A bit more to the right, and bigger")
    overlay.transform([
      "car": DrawingTransform(around: middle, scale: 1.3, dx: screen.frame.width * 0.1)
    ])
    await rest(1.8)
    let still = await load { await rest(2) }

    print("Let it spin")
    car.isSpinning = true
    overlay.reshape(["car": car])
    await rest(0.5)
    let spinning = await load { await rest(4) }
    overlay.remove(nil)
    await rest(0.6)
    overlay.tearDown()
    print("Processor load: still \(still) %, spinning \(spinning) % of one core")
  }

  private static func rest(_ seconds: Double) async {
    try? await Task.sleep(for: .seconds(seconds))
  }

  private static func load(_ work: () async -> Void) async -> Double {
    func used() -> Double {
      var usage = rusage()
      getrusage(RUSAGE_SELF, &usage)
      let parts = [usage.ru_utime, usage.ru_stime]
      return parts.reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1e6 }
    }
    let (start, before) = (ContinuousClock.now, used())
    await work()
    let length = (ContinuousClock.now - start) / .seconds(1)
    return ((used() - before) / length * 1000).rounded() / 10
  }
}
