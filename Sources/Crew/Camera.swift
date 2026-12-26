import AppKit
import WebKit
import WingsuitCore

/// Takes a picture of what has been built.
protocol Photographing: Sendable {
  /// Whether there's a picture in `file` afterwards. One the size of a phone is next to it, called "phone.png".
  func picture(of showing: CodingProject.Showing, in folder: URL, to file: URL) async -> Bool
}

/// Opens the page in a window nobody sees. It needs no browser and no permission.
struct PageCamera: Photographing {
  let workshop: Workshop

  func picture(of showing: CodingProject.Showing, in folder: URL, to file: URL) async -> Bool {
    if let page = showing.page, showing.url == nil {
      let url = folder.appending(path: page)
      guard FileManager.default.fileExists(atPath: url.path) else { return false }
      return await Self.shoot(url, readsFrom: folder, to: file)
    }
    guard let address = showing.url, let url = URL(string: address),
      ["localhost", "127.0.0.1", "[::1]"].contains(url.host() ?? "")
    else { return false }
    let server = showing.start.flatMap { try? workshop.start($0, in: folder) }
    defer { server?.end() }
    guard await Self.answers(url, while: server) else { return false }
    return await Self.shoot(url, readsFrom: nil, to: file)
  }

  static func shoot(_ url: URL, readsFrom folder: URL?, to file: URL) async -> Bool {
    let phone = file.deletingLastPathComponent().appending(path: "phone.png")
    try? FileManager.default.removeItem(at: phone)
    let isThere = await Studio.shoot(
      url, readsFrom: folder, size: CGSize(width: 1280, height: 860), to: file)
    if isThere {
      _ = await Studio.shoot(
        url, readsFrom: folder, size: CGSize(width: 390, height: 844), to: phone)
    }
    return isThere
  }

  /// A server takes a moment to start, some of them a minute.
  static func answers(_ url: URL, while server: Shell.Running?) async -> Bool {
    var request = URLRequest(url: url)
    request.timeoutInterval = 3
    let end = ContinuousClock.now + .seconds(90)
    while ContinuousClock.now < end, server?.isAlive != false {
      if let (_, response) = try? await URLSession.shared.data(for: request),
        (response as? HTTPURLResponse)?.statusCode ?? 500 < 500
      {
        return true
      }
      try? await Task.sleep(for: .milliseconds(500))
    }
    return false
  }
}

@MainActor
private enum Studio {
  /// The whole page, as far down as anybody would look at a picture.
  private static let deepest = 3600.0

  static func shoot(
    _ url: URL, readsFrom folder: URL?, size: CGSize, to file: URL
  ) async -> Bool {
    let setup = WKWebViewConfiguration()
    setup.websiteDataStore = .nonPersistent()
    let view = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: setup)
    // Without a window some pages never paint. This one is never shown.
    let window = NSWindow(
      contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    defer { window.close() }
    if let folder {
      view.loadFileURL(url, allowingReadAccessTo: folder)
    } else {
      view.load(URLRequest(url: url))
    }
    let end = ContinuousClock.now + .seconds(20)
    repeat {
      try? await Task.sleep(for: .milliseconds(200))
    } while view.isLoading
      && ContinuousClock.now < end
    // Fonts, pictures, and whatever slides in at the beginning.
    try? await Task.sleep(for: .seconds(2))
    let height =
      (try? await view.evaluateJavaScript(
        "Math.max(document.documentElement.scrollHeight, document.body ? document.body.scrollHeight : 0)"
      ) as? Double) ?? size.height
    if height > size.height * 1.08 { await unroll(view, to: min(height, deepest)) }
    let shot = WKSnapshotConfiguration()
    shot.afterScreenUpdates = true
    guard let image = try? await view.takeSnapshot(configuration: shot),
      let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data),
      let png = bitmap.representation(using: .png, properties: [:])
    else { return false }
    return (try? png.write(to: file)) != nil
  }

  /// Makes the view as high as the page. What was as high as the window, such as a big picture at the top, stays as high as it was.
  private static func unroll(_ view: WKWebView, to height: Double) async {
    let keep = """
      for (const one of document.querySelectorAll('body, body *')) {
        const look = getComputedStyle(one), now = one.getBoundingClientRect().height;
        if (Math.abs(now - innerHeight) < innerHeight * 0.35 && (look.minHeight !== '0px' && look.minHeight !== 'auto')) one.style.minHeight = look.minHeight;
        if (look.position === 'fixed') one.style.position = 'absolute';
      }
      """
    _ = try? await view.evaluateJavaScript(keep + "; 0")
    view.window?.setContentSize(CGSize(width: view.frame.width, height: height))
    view.frame.size.height = height
    // What slides in when somebody scrolls down does it now.
    _ = try? await view.evaluateJavaScript("window.dispatchEvent(new Event('scroll')); 0")
    try? await Task.sleep(for: .milliseconds(1200))
  }
}

/// For trying the camera out on a page.
public enum CameraTrial {
  public static func shoot(_ page: URL, to file: URL) async -> Bool {
    await PageCamera.shoot(
      page, readsFrom: page.isFileURL ? page.deletingLastPathComponent() : nil, to: file)
  }
}
