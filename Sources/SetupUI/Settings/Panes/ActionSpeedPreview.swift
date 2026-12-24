import SwiftUI
import WingsuitCore

/// Shows once how fast the cursor moves whenever the speed changes. Still the rest of the time.
struct ActionSpeedPreview: View {
  var speed: ActionSpeed
  @State private var isAtEnd = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    GeometryReader { space in
      let inset = 14.0
      ZStack(alignment: .leading) {
        Capsule().fill(.quaternary).frame(height: 2).padding(.horizontal, inset)
        HStack {
          target
          Spacer()
          target
        }
        .padding(.horizontal, inset - 4)
        Image(systemName: "cursorarrow")
          .font(.system(size: 17, weight: .semibold))
          .foregroundStyle(DesignTokens.Palette.skySignal.color)
          .shadow(color: DesignTokens.Palette.skySignal.opacity(0.5).color, radius: 4)
          .offset(x: isAtEnd ? space.size.width - inset - 8 : inset - 6, y: 8)
      }
      .frame(maxHeight: .infinity)
    }
    .frame(height: 34)
    .contentShape(.rect)
    .onTapGesture { move() }
    .onChange(of: speed) { move() }
    .accessibilityHidden(true)
  }

  private var target: some View {
    Circle().strokeBorder(.tertiary, lineWidth: 1.5).background(.background, in: .circle)
      .frame(width: 9, height: 9)
  }

  private func move() {
    let seconds = speed.glide / .seconds(1)
    withAnimation(reduceMotion ? nil : .smooth(duration: seconds)) { isAtEnd.toggle() }
  }
}
