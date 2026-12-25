import AppKit
import SwiftUI
import WingsuitCore

/// What's on the desk: made-up content in real macOS windows. Nothing of the user's.

struct Desktop: View {
  var app: String

  var body: some View {
    ZStack(alignment: .top) {
      MeshGradient(
        width: 4, height: 4,
        points: [
          [0, 0], [0.33, 0], [0.7, 0], [1, 0], [0, 0.3], [0.28, 0.38], [0.72, 0.24], [1, 0.34],
          [0, 0.7], [0.4, 0.62], [0.66, 0.76], [1, 0.64], [0, 1], [0.3, 1], [0.7, 1], [1, 1],
        ],
        colors: [
          c(0x0B1E5B), c(0x173C9E), c(0x2A62D8), c(0x4C8BF5), c(0x12307F), c(0x2F6BE8), c(0x7FB2FF),
          c(0x5B7DF0), c(0x3C2E9A), c(0x8A63E0), c(0xF29BB0), c(0xFFB48A), c(0x1A1450), c(0x5A2F9C),
          c(0xD8628F), c(0xFF9A6B),
        ])
      HStack(spacing: 22) {
        Text(app).fontWeight(.bold)
        ForEach(["File", "Edit", "View", "Window", "Help"], id: \.self) { Text($0) }
        Spacer()
        Image(systemName: "battery.100")
        Image(systemName: "wifi")
        Image(systemName: "switch.2")
        Text("Thu 24 Dec  20:41")
      }
      .font(.system(size: 13.5, weight: .medium)).foregroundStyle(.white)
      .padding(.horizontal, 22).frame(height: 33)
    }
  }

  private func c(_ hex: UInt32) -> Color {
    Color(
      .sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
      blue: Double(hex & 255) / 255)
  }
}

@MainActor @Observable
final class Letter {
  var text = ""
  var isTyping = false
}

struct Compose: View {
  let letter: Letter

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      row("To:") {
        Text("Anna").font(.system(size: 17)).padding(.horizontal, 11).padding(.vertical, 3)
          .background(Color.accentColor.opacity(0.18), in: .capsule)
      }
      row("Subject:") { Text("Dinner").font(.system(size: 17)) }
      HStack(alignment: .bottom, spacing: 1) {
        (Text(letter.text)
          + Text(letter.isTyping ? "|" : "").foregroundStyle(Color.accentColor))
          .font(.system(size: 25)).lineSpacing(9)
      }
      .padding(26)
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color(nsColor: .textBackgroundColor))
    .navigationTitle(besideTheLights + "New Message")
    .toolbar {
      ToolbarItem { Button("Attach", systemImage: "paperclip") {} }
      ToolbarItem { Button("Format", systemImage: "textformat") {} }
      ToolbarSpacer(.fixed)
      ToolbarItem {
        Button("Send", systemImage: "paperplane.fill") {}.buttonStyle(.glassProminent)
      }
    }
  }

  private func row(_ name: String, @ViewBuilder _ value: () -> some View) -> some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Text(name).font(.system(size: 17)).foregroundStyle(.secondary)
        value()
        Spacer()
      }
      .padding(.horizontal, 26).frame(height: 46)
      Divider().padding(.leading, 26)
    }
  }
}

/// A chat, with letters big enough for a film.
@MainActor @Observable
final class Talk {
  var text = ""
  var isTyping = false
  var sent: String?
}

struct Chat: View {
  let talk: Talk

  var body: some View {
    VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 12) {
        Spacer(minLength: 0)
        bubble("Made it home! Such a nice evening", isOwn: false)
          .frame(maxWidth: .infinity, alignment: .leading)
        if let sent = talk.sent {
          HStack {
            Spacer(minLength: 60)
            bubble(sent, isOwn: true)
          }
          .transition(.scale(scale: 0.6, anchor: .bottomTrailing).combined(with: .opacity))
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 30).padding(
        .bottom, 20)
      HStack(alignment: .bottom, spacing: 14) {
        ZStack(alignment: .topLeading) {
          if talk.text.isEmpty, !talk.isTyping {
            Text("Message").foregroundStyle(.tertiary)
          }
          Text(talk.text) + Text(talk.isTyping ? "|" : "").foregroundStyle(Color.accentColor)
        }
        .font(.system(size: 34)).lineSpacing(5)
        .frame(maxWidth: .infinity, minHeight: 42, alignment: .topLeading)
        .padding(.horizontal, 22).padding(.vertical, 13)
        .overlay {
          RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(
            .quaternary, lineWidth: 1.5)
        }
        Image(systemName: "arrow.up").font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
          .frame(width: 56, height: 56)
          .background(talk.text.isEmpty ? Color.gray.opacity(0.4) : .accentColor, in: .circle)
          .padding(.bottom, 2)
      }
      .padding(.horizontal, 24).padding(.bottom, 24)
    }
    .background(Color(nsColor: .textBackgroundColor))
    .navigationTitle(besideTheLights + "Anna")
    .animation(.spring(duration: 0.34, bounce: 0.28), value: talk.sent)
    .animation(.smooth(duration: 0.16), value: talk.text.count > 36)
  }

  private func bubble(_ text: String, isOwn: Bool) -> some View {
    Text(text).font(.system(size: 31)).lineSpacing(4)
      .foregroundStyle(isOwn ? .white : .primary)
      .padding(.horizontal, 22).padding(.vertical, 13)
      .background(
        isOwn ? Color.accentColor : Color(nsColor: .quaternaryLabelColor),
        in: .rect(cornerRadius: 26, style: .continuous))
  }
}

/// What a coding agent shows while it works, in letters big enough for a film.
@MainActor @Observable
final class AgentRun {
  let task: String
  var lines: [String]
  var isDone: Bool
  /// Kaido has read it.
  var isSeen = false
  var typed = ""
  var isTyping = false

  init(_ task: String, _ lines: [String], isDone: Bool) {
    (self.task, self.lines, self.isDone) = (task, lines, isDone)
  }
}

struct AgentWindow: View {
  let run: AgentRun
  var number: Int
  private let green = Color(.sRGB, red: 0.36, green: 0.90, blue: 0.56)
  private let amber = Color(.sRGB, red: 1.0, green: 0.76, blue: 0.36)

  var body: some View {
    VStack(alignment: .leading, spacing: 19) {
      Text(run.task).font(.system(size: 38, weight: .bold)).foregroundStyle(.white)
      ForEach(Array(run.lines.enumerated()), id: \.offset) { index, line in
        let isQuestion = line.hasSuffix("?")
        Text(line).foregroundStyle(isQuestion ? amber : .white.opacity(0.62))
        if isQuestion {
          (Text("› ").foregroundStyle(.white.opacity(0.45)) + Text(run.typed)
            + Text(run.isTyping || run.typed.isEmpty ? "▍" : "").foregroundStyle(
              Color.accentColor))
            .foregroundStyle(.white)
        }
      }
      if run.isDone {
        Text("✓ Done").fontWeight(.bold).foregroundStyle(green)
          .transition(.scale(scale: 0.7, anchor: .leading).combined(with: .opacity))
      }
      Spacer(minLength: 0)
    }
    .font(.system(size: 26, weight: .medium, design: .monospaced))
    .lineLimit(1)
    .padding(.horizontal, 26).padding(.top, 26)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(Color(.sRGB, red: 0.065, green: 0.075, blue: 0.115))
    .overlay {
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .strokeBorder(run.isDone ? green : amber, lineWidth: 4).padding(5)
        .opacity(run.isSeen ? 0.95 : 0)
    }
    .navigationTitle(besideTheLights + "Agent \(number)")
    .animation(.smooth(duration: 0.22), value: run.isSeen)
    .animation(.spring(duration: 0.32, bounce: 0.3), value: run.isDone)
  }
}

/// The title would lie under the three drawn buttons.
private let besideTheLights = String(repeating: "\u{2003}", count: 5)

/// A picture of the made-up holiday film, rendered by film/scripts/sea.py.
struct Clip: View {
  var name: String
  @MainActor private static var loaded: [String: NSImage] = [:]

  var body: some View {
    Color.black.overlay {
      if let image = Self.image(name) { Image(nsImage: image).resizable().scaledToFill() }
    }
    .clipped()
  }

  @MainActor private static func image(_ name: String) -> NSImage? {
    if let image = loaded[name] { return image }
    let file = FilmOptions.pictures.appending(path: "clips/\(name).jpg")
    loaded[name] = NSImage(contentsOf: file)
    return loaded[name]
  }
}

/// A video editor as people know them: clips, viewer, and a timeline with picture strips and sound.
struct FilmEditor: View {
  private static let clips = [
    ("sunset", "00:12:08"), ("swell", "00:08:21"), ("morning", "00:21:14"), ("glitter", "00:06:02"),
    ("dusk", "00:14:19"), ("morning", "00:09:11"),
  ]
  private let ink = Color.white.opacity(0.86)
  private let quiet = Color.white.opacity(0.46)

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        browser.frame(width: 296).background(Color(white: 0.115))
        Rectangle().fill(.black).frame(width: 1)
        viewer
      }
      Rectangle().fill(.black).frame(height: 1)
      timeline.frame(height: 236).background(Color(white: 0.10))
    }
    .foregroundStyle(ink).font(.system(size: 12))
    .background(Color(white: 0.085))
    .environment(\.colorScheme, .dark)
    .navigationTitle(besideTheLights + "Holiday")
    .navigationSubtitle(besideTheLights + " 4K, 25 frames")
    .toolbar {
      ToolbarItem { Button("Undo", systemImage: "arrow.uturn.backward") {} }
      ToolbarItem { Button("Titles", systemImage: "textformat") {} }
      ToolbarSpacer(.fixed)
      ToolbarItem { Button("Share", systemImage: "square.and.arrow.up") {} }
    }
  }

  private var browser: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Clips").fontWeight(.semibold)
        Spacer()
        Text("6").foregroundStyle(quiet)
      }
      LazyVGrid(columns: [GridItem(spacing: 10), GridItem()], spacing: 10) {
        ForEach(Array(Self.clips.enumerated()), id: \.offset) { index, clip in
          VStack(alignment: .leading, spacing: 4) {
            Clip(name: clip.0).frame(height: 72).clipShape(.rect(cornerRadius: 4))
              .overlay {
                if index == 0 {
                  RoundedRectangle(cornerRadius: 4).strokeBorder(.yellow, lineWidth: 2)
                }
              }
            HStack {
              Text("A00\(index + 3)")
              Spacer()
              Text(clip.1.dropFirst(3)).monospacedDigit()
            }
            .font(.system(size: 9.5)).foregroundStyle(quiet)
          }
        }
      }
      Spacer(minLength: 0)
    }
    .padding(14)
  }

  private var viewer: some View {
    VStack(spacing: 0) {
      Clip(name: "sunset").aspectRatio(16 / 9, contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 16).padding(.top, 14)
      HStack(spacing: 20) {
        Text("00:01:24:11").font(.system(size: 14, weight: .medium)).monospacedDigit()
        Spacer()
        Image(systemName: "backward.frame.fill")
        Image(systemName: "play.fill").font(.system(size: 18))
        Image(systemName: "forward.frame.fill")
        Spacer()
        Text("Fit").foregroundStyle(quiet)
        Image(systemName: "arrow.up.left.and.arrow.down.right").foregroundStyle(quiet)
      }
      .padding(.horizontal, 20).frame(height: 46)
    }
  }

  private var timeline: some View {
    GeometryReader { place in
      let width = place.size.width - 28
      ZStack(alignment: .topLeading) {
        ruler(width).offset(x: 14, y: 6)
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 2) {
            Color.clear.frame(width: width * 0.12)
            Text("At the sea").font(.system(size: 10, weight: .medium)).padding(.leading, 7)
              .frame(width: width * 0.17, height: 22, alignment: .leading)
              .background(Color(red: 0.48, green: 0.34, blue: 0.78), in: .rect(cornerRadius: 4))
          }
          HStack(spacing: 2) {
            strip("morning", width * 0.20)
            strip("sunset", width * 0.27)
            strip("swell", width * 0.12)
            strip("glitter", width * 0.17)
            strip("dusk", width * 0.23)
          }
          wave(width * 0.985, 40, Color(red: 0.20, green: 0.47, blue: 0.86), seed: 3)
          wave(width * 0.80, 40, Color(red: 0.16, green: 0.58, blue: 0.40), seed: 9)
        }
        .padding(.leading, 14).padding(.top, 34)
        playhead.offset(x: 14 + width * 0.33, y: 4)
      }
    }
  }

  /// One picture after the other, as long as the clip is.
  private func strip(_ name: String, _ width: CGFloat) -> some View {
    HStack(spacing: 0) {
      ForEach(0..<max(1, Int((width / 92).rounded(.up))), id: \.self) { _ in
        Clip(name: name).frame(width: 92, height: 62)
      }
    }
    .frame(width: width, height: 62, alignment: .leading).clipShape(.rect(cornerRadius: 5))
    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.22)) }
  }

  private func wave(_ width: CGFloat, _ height: CGFloat, _ color: Color, seed: Double) -> some View
  {
    Canvas { context, size in
      var path = Path()
      var x = 1.0
      while x < size.width - 1 {
        let slow = 0.55 + 0.45 * sin(x / 61 + seed) * sin(x / 23 + seed * 2)
        let fast = abs(sin(x * 1.7 + seed) * cos(x * 0.73 + seed) * sin(x * 0.31))
        let level = (0.08 + 0.86 * slow * (0.25 + 0.75 * fast)) * (size.height - 8) / 2
        path.move(to: CGPoint(x: x, y: size.height / 2 - level))
        path.addLine(to: CGPoint(x: x, y: size.height / 2 + level))
        x += 1.5
      }
      context.stroke(path, with: .color(.white.opacity(0.72)), lineWidth: 0.9)
    }
    .frame(width: width, height: height).background(color.opacity(0.62), in: .rect(cornerRadius: 5))
  }

  private func ruler(_ width: CGFloat) -> some View {
    Canvas { context, size in
      for index in 0...60 {
        let x = size.width * Double(index) / 60
        let isLong = index % 10 == 0
        var tick = Path()
        tick.move(to: CGPoint(x: x, y: isLong ? 8 : 14))
        tick.addLine(to: CGPoint(x: x, y: 20))
        context.stroke(tick, with: .color(.white.opacity(isLong ? 0.5 : 0.22)), lineWidth: 1)
        if isLong, index < 60 {
          context.draw(
            Text("00:0\(index / 20):\(index % 20 == 0 ? "00" : "30")").font(.system(size: 9))
              .foregroundStyle(.white.opacity(0.5)), at: CGPoint(x: x + 5, y: 8), anchor: .leading)
        }
      }
    }
    .frame(width: width, height: 22)
  }

  private var playhead: some View {
    VStack(spacing: 0) {
      UnevenRoundedRectangle(
        topLeadingRadius: 3, bottomLeadingRadius: 6, bottomTrailingRadius: 6, topTrailingRadius: 3
      )
      .fill(.red).frame(width: 12, height: 14)
      Rectangle().fill(.red).frame(width: 1.5, height: 210)
    }
    .offset(x: -6)
  }
}

struct Worksheet: View {
  var body: some View {
    ZStack {
      Color(white: 0.86)
      VStack(alignment: .leading, spacing: 0) {
        Text("Fractions").font(.custom("Georgia-Bold", size: 32))
        Text("Work out. Write your answer as a mixed number.")
          .font(.custom("Georgia", size: 19)).foregroundStyle(.black.opacity(0.7)).padding(.top, 8)
        ForEach(Array([("1", "2", "3", "4"), ("2", "3", "5", "6")].enumerated()), id: \.offset) {
          index, sum in
          HStack(spacing: 14) {
            Text("\(index + 1)").foregroundStyle(.black.opacity(0.45)).font(
              .custom("Georgia", size: 19))
            Printed(top: sum.0, bottom: sum.1)
            Text("+")
            Printed(top: sum.2, bottom: sum.3)
            Text("=")
          }
          .font(.custom("Georgia", size: 25)).padding(.top, index == 0 ? 50 : 84)
        }
        Spacer()
      }
      .foregroundStyle(.black)
      .padding(54).frame(width: 800, height: 640, alignment: .topLeading)
      .background(.white).shadow(color: .black.opacity(0.2), radius: 12, y: 4)
      .offset(y: 26)
    }
    .navigationTitle(besideTheLights + "Fractions.pdf")
    .navigationSubtitle(besideTheLights + " Page 4 of 12")
    .toolbar {
      ToolbarItem { Button("Smaller", systemImage: "minus.magnifyingglass") {} }
      ToolbarItem { Button("Larger", systemImage: "plus.magnifyingglass") {} }
      ToolbarSpacer(.fixed)
      ToolbarItem { Button("Share", systemImage: "square.and.arrow.up") {} }
    }
  }
}

private struct Printed: View {
  var top: String
  var bottom: String
  var body: some View {
    VStack(spacing: 3) {
      Text(top)
      Rectangle().frame(width: 24, height: 1.6)
      Text(bottom)
    }
  }
}

/// Looks like the window in front although the user's own app stays in front.
final class SetWindow: NSWindow {
  override var isKeyWindow: Bool { true }
  override var isMainWindow: Bool { true }
  override var canBecomeKey: Bool { false }

  static func make<Content: View>(_ view: Content, _ rect: NSRect) -> SetWindow {
    let host = NSHostingController(rootView: view)
    host.sceneBridgingOptions = [.title, .toolbars]
    let window = SetWindow(
      contentRect: rect,
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.contentViewController = host
    window.toolbarStyle = .unified
    window.isReleasedWhenClosed = false
    window.setFrame(rect, display: true)
    window.animationBehavior = .none
    drawLights(on: window)
    return window
  }
}

@MainActor func drawLights(on window: NSWindow) {
  // macOS puts a sign that the window is being recorded over its three buttons. So these are drawn.
  let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
  let colors: [NSColor] = [.systemRed, .systemYellow, .systemGreen]
  if let frame = window.standardWindowButton(.closeButton)?.superview {
    for (kind, color) in zip(kinds, colors) {
      guard let button = window.standardWindowButton(kind) else { continue }
      let light = NSView(frame: button.frame)
      light.wantsLayer = true
      light.layer?.backgroundColor = color.cgColor
      light.layer?.cornerRadius = button.frame.height / 2
      button.isHidden = true
      frame.addSubview(light)
    }
  }
}
