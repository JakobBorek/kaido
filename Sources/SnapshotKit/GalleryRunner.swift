import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import WingsuitCore

/// Runs the gallery command:
///
///     wingsuit-gallery [--out DIR] [--scene PREFIX] [--appearance light|dark] [--list]
public enum GalleryRunner {
  @MainActor
  public static func run(_ scenes: [GalleryScene]) -> Never {
    let arguments = CommandLine.arguments
    func option(_ name: String) -> String? {
      guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else {
        return nil
      }
      return arguments[index + 1]
    }
    let prefix = option("--scene") ?? ""
    // Shows that windows, glass and capture work on this Mac: --scene gallery-check.
    let wanted = prefix == check.id ? [check] : scenes.filter { $0.id.hasPrefix(prefix) }
    if arguments.contains("--list") {
      for scene in wanted { print(scene.id) }
      exit(0)
    }
    if arguments.contains("--review") {
      let picked = prefix.isEmpty ? DesignReview.essentials(of: scenes) : wanted
      DesignReview.run(picked, answers: URL(filePath: option("--out") ?? "build/design-review.md"))
    }
    let folder = URL(filePath: option("--out") ?? "build/gallery", directoryHint: .isDirectory)
    let appearances = option("--appearance").map { [$0] } ?? ["light", "dark"]

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.finishLaunching()
    Task { @MainActor in
      var failures = 0
      do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      } catch {
        print("error: \(error)")
        exit(1)
      }
      for scene in wanted {
        for appearance in appearances {
          app.appearance = NSAppearance(named: appearance == "dark" ? .darkAqua : .aqua)
          do {
            let stage = try Stage(size: scene.size, isDark: appearance == "dark")
            await scene.present(stage)
            try await Task.sleep(for: scene.settle)
            let image = try await stage.capture()
            stage.close()
            let file = folder.appending(path: "\(scene.id)-\(appearance).png")
            try write(image, to: file)
            print(file.path)
          } catch {
            failures += 1
            print("error: \(scene.id) (\(appearance)): \(error)")
          }
        }
      }
      exit(failures == 0 && !wanted.isEmpty ? 0 : 1)
    }
    app.run()
    exit(0)
  }

  private static let check = GalleryScene(
    id: "gallery-check", size: CGSize(width: 640, height: 240)
  ) {
    Text("Gallery check").font(.title2).padding(.horizontal, 32).padding(.vertical, 16)
      .glassEffect(.regular, in: .rect(cornerRadius: DesignTokens.Radius.bar))
      .padding(40)
  }

  private static func write(_ image: CGImage, to url: URL) throws {
    guard
      let destination = CGImageDestinationCreateWithURL(
        url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
  }
}
