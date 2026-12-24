import SwiftUI

/// Text styles that follow the user's text size.
///
/// macOS ignores `dynamicTypeSize` for text styles, so larger sizes are worked out here. At the
/// standard size these are exactly the system's styles.
enum SetupStyle: CaseIterable {
  case hero, title, headline, body, callout, caption

  private var standard: Font {
    switch self {
    case .hero: .largeTitle.weight(.semibold)
    case .title: .title2.weight(.semibold)
    case .headline: .headline
    case .body: .body
    case .callout: .callout
    case .caption: .subheadline
    }
  }

  var points: Double {
    switch self {
    case .hero: 26
    case .title: 17
    case .headline, .body: 13
    case .callout: 12
    case .caption: 11
    }
  }

  private var weight: Font.Weight {
    switch self {
    case .hero, .title, .headline: .semibold
    case .body, .callout, .caption: .regular
    }
  }

  func font(_ size: DynamicTypeSize) -> Font {
    size == .large ? standard : .system(size: points * Self.scale(size), weight: weight)
  }

  /// Big headlines grow more slowly than text, as in the system's own tables.
  static func scale(_ size: DynamicTypeSize) -> Double {
    switch size {
    case .xSmall: 0.85
    case .small: 0.9
    case .medium: 0.95
    case .large: 1
    case .xLarge: 1.12
    case .xxLarge: 1.24
    case .xxxLarge: 1.36
    case .accessibility1: 1.6
    case .accessibility2: 1.8
    case .accessibility3: 2
    case .accessibility4: 2.2
    case .accessibility5: 2.4
    @unknown default: 1
    }
  }
}

private struct SetupFont: ViewModifier {
  @Environment(\.dynamicTypeSize) private var size
  var style: SetupStyle

  func body(content: Content) -> some View { content.font(style.font(size)) }
}

/// Gives standard controls, which take their font from around them, the user's text size.
private struct SetupTextSize: ViewModifier {
  @Environment(\.dynamicTypeSize) private var size

  func body(content: Content) -> some View {
    if size == .large {
      content
    } else {
      content.font(SetupStyle.body.font(size)).buttonStyle(SizedButtonStyle(size: size))
        .controlSize(size > .xxLarge ? .extraLarge : size > .large ? .large : .regular)
    }
  }
}

/// The system's own button with a label in the user's text size, which it would otherwise ignore.
private struct SizedButtonStyle: PrimitiveButtonStyle {
  var size: DynamicTypeSize

  func makeBody(configuration: Configuration) -> some View {
    Button(role: configuration.role) {
      configuration.trigger()
    } label: {
      configuration.label.font(SetupStyle.body.font(size))
    }
    .buttonStyle(.automatic)
  }
}

extension View {
  func setupFont(_ style: SetupStyle) -> some View { modifier(SetupFont(style: style)) }
  func setupTextSize() -> some View { modifier(SetupTextSize()) }
}

/// What the gallery and tests set, in place of the system's values.
struct ViewPose {
  var typeSize = DynamicTypeSize.large
  var direction = LayoutDirection.leftToRight
}

private struct Posing: ViewModifier {
  var pose: ViewPose?

  func body(content: Content) -> some View {
    if let pose {
      // The window never takes the keyboard, so the views are told that it's in use.
      content.environment(\.dynamicTypeSize, pose.typeSize)
        .environment(\.layoutDirection, pose.direction)
        .environment(\.controlActiveState, .key)
        .environment(\.appearsActive, true)
    } else {
      content
    }
  }
}

extension View {
  func posing(_ pose: ViewPose?) -> some View { modifier(Posing(pose: pose)) }
}
