import AppKit
import SwiftUI
import WingsuitCore

/// The app's icon. Outside the app bundle, where there's none, a drawn one takes its place.
struct WingsuitIcon: View {
  var size: Double

  var body: some View {
    Group {
      if let icon = Self.bundled {
        Image(nsImage: icon).resizable().interpolation(.high)
      } else {
        DrawnIcon(size: size)
      }
    }
    .frame(width: size, height: size)
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityHidden(true)
  }

  @MainActor static let bundled: NSImage? =
    Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init)

  /// The icon as a picture, for dragging.
  @MainActor static func image(size: Double) -> NSImage {
    if let bundled { return bundled }
    let renderer = ImageRenderer(content: DrawnIcon(size: size).frame(width: size, height: size))
    renderer.scale = 2
    return renderer.nsImage ?? NSImage(size: NSSize(width: size, height: size))
  }
}

private struct DrawnIcon: View {
  var size: Double

  var body: some View {
    let palette = DesignTokens.Palette.self
    RoundedRectangle(cornerRadius: size * 0.185, style: .continuous)
      .fill(
        LinearGradient(
          colors: [palette.deepNavy.color.mix(with: .white, by: 0.14), palette.deepNavy.color],
          startPoint: .top, endPoint: .bottom)
      )
      .overlay {
        Drop().fill(
          LinearGradient(
            colors: [
              palette.skySignal.color.mix(with: .white, by: 0.5), palette.skySignal.color,
              palette.skySignal.color.mix(with: .black, by: 0.2),
            ],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .padding(size * 0.2)
      }
      .overlay {
        RoundedRectangle(cornerRadius: size * 0.185, style: .continuous)
          .strokeBorder(palette.hairline.color, lineWidth: max(0.5, size / 128))
      }
      .padding(size * 0.05)
  }
}

/// The outline of the drop in the bar.
private struct Drop: Shape {
  func path(in rect: CGRect) -> Path {
    Path { path in
      for degree in 0..<360 {
        let angle = Double(degree) / 180 * .pi
        let wave = 0.55 * sin(2 * angle) + 0.45 * sin(3 * angle) + 0.2 * sin(4 * angle)
        let radius = min(rect.width, rect.height) / 2 * 0.9 * (1 + 0.1 * wave)
        let point = CGPoint(
          x: rect.midX + cos(angle) * radius, y: rect.midY - sin(angle) * radius)
        if degree == 0 { path.move(to: point) } else { path.addLine(to: point) }
      }
      path.closeSubpath()
    }
  }
}
