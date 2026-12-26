import AppKit
import PDFKit
import UniformTypeIdentifiers
import Vision
import WingsuitCore

/// The words of a file, whatever kind it is. Everything is read here, by macOS itself.
enum Texts {
  /// Nobody has to read these to help somebody, and what's in them mustn't go anywhere.
  static func isPrivate(_ file: URL) -> Bool {
    let path = file.standardizedFileURL.resolvingSymlinksInPath().path.lowercased()
    let home = FileManager.default.homeDirectoryForCurrentUser.path.lowercased()
    let folders = [
      "/.ssh/", "/.aws/", "/.gnupg/", "/.kube/", "/.codex/", "/.claude/", "/.config/gh/",
      "/library/keychains/", "/library/cookies/", "/library/messages/", "/library/mail/",
      "/library/safari/", "/library/application support/",
    ]
    let ends = ["pem", "key", "p12", "pfx", "keychain", "keychain-db", "kdbx", "env", "netrc"]
    let name = file.lastPathComponent.lowercased()
    return folders.contains(where: path.contains) || ends.contains(file.pathExtension.lowercased())
      || name.hasPrefix(".env") || name.hasPrefix("id_rsa") || name.hasPrefix("id_ed25519")
      || path.hasPrefix(home + "/.") || path.hasPrefix("/private/etc") || path.hasPrefix("/etc")
  }

  /// Nil when it has no words, or none that can be read.
  static func of(_ file: URL) async -> String? {
    let type = (try? file.resourceValues(forKeys: [.contentTypeKey]))?.contentType
    let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    guard size < 300_000_000 else { return nil }
    if type?.conforms(to: .pdf) == true { return await pdf(file) }
    if type?.conforms(to: .image) == true { return await image(file) }
    switch file.pathExtension.lowercased() {
    case "pptx", "xlsx", "xlsm", "key", "numbers", "pages", "epub", "ods", "odp", "eml", "emlx":
      return await imported(file)
    case "docx", "doc", "rtf", "rtfd", "odt", "webarchive", "html", "htm", "wordml":
      if let text = styled(file) { return text }
      return await imported(file)
    default:
      if let text = plain(file, size: size) { return text }
      return await imported(file)
    }
  }

  private static func plain(_ file: URL, size: Int) -> String? {
    guard size < 20_000_000, let data = try? Data(contentsOf: file, options: .mappedIfSafe),
      // A program or a picture under another name has these, a text never.
      !data.prefix(8000).contains(0)
    else { return nil }
    return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
  }

  private static func styled(_ file: URL) -> String? {
    var options: [NSAttributedString.DocumentReadingOptionKey: Any] = [:]
    if ["html", "htm"].contains(file.pathExtension.lowercased()) {
      // Without this it would load pictures from the internet, and only on the main thread.
      guard let data = try? Data(contentsOf: file) else { return nil }
      return Markup.words(String(decoding: data, as: UTF8.self))
    }
    options[.defaultAttributes] = [:] as [NSAttributedString.Key: Any]
    let text = try? NSAttributedString(url: file, options: options, documentAttributes: nil)
    return text.map(\.string).flatMap { $0.isEmpty ? nil : $0 }
  }

  private static func pdf(_ file: URL) async -> String? {
    guard let document = PDFDocument(url: file), !document.isLocked else { return nil }
    var pages: [String] = []
    var pictures = 0
    for index in 0..<min(document.pageCount, 1500) {
      guard let page = document.page(at: index) else { continue }
      var words = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      // A scanned page is a picture. Reading one takes about half a second.
      if words.count < 12, pictures < 25 {
        pictures += 1
        let bounds = page.bounds(for: .mediaBox)
        let scale = 1800 / max(bounds.width, bounds.height, 1)
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        var area = CGRect(origin: .zero, size: size)
        if let image = page.thumbnail(of: size, for: .mediaBox)
          .cgImage(forProposedRect: &area, context: nil, hints: nil)
        {
          words = await seen(image) ?? words
        }
      }
      if !words.isEmpty { pages.append("[page \(index + 1)]\n\(words)") }
    }
    return pages.isEmpty ? nil : pages.joined(separator: "\n\n")
  }

  private static func image(_ file: URL) async -> String? {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: 3000,
          kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    else { return nil }
    return await seen(image)
  }

  private static let queue = DispatchQueue(label: "dev.wingsuit.scans", qos: .userInitiated)
  private enum Care: Sendable { case unused, gettingReady, ready }
  private static let care = Shared(Care.unused)

  /// The careful way of reading a picture takes a whole minute the first time a new version of the app uses it, because macOS prepares its model for the
  /// chip, and 0.2 seconds from then on. So that happens before anybody needs it.
  static func warmUp() {
    var isFirst = false
    care.update { state in
      isFirst = state == .unused
      if isFirst { state = .gettingReady }
    }
    guard isFirst,
      let context = CGContext(
        data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
      let image = context.makeImage()
    else { return }
    nonisolated(unsafe) let empty = image
    DispatchQueue.global(qos: .utility).async {
      _ = look(at: empty, .accurate)
      care.value = .ready
    }
  }

  private static func seen(_ image: CGImage) async -> String? {
    nonisolated(unsafe) let image = image
    // Vision blocks its thread, so it has one of its own.
    return await withCheckedContinuation { continuation in
      queue.async {
        // Until it's ready, the quick way has to do. It mistakes an "l" for a "1" now and then.
        continuation.resume(
          returning: look(at: image, care.value == .ready ? .accurate : .fast))
      }
    }
  }

  private static func look(
    at image: CGImage, _ level: VNRequestTextRecognitionLevel
  ) -> String? {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = level
    request.usesLanguageCorrection = true
    request.automaticallyDetectsLanguage = true
    guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return nil }
    let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    return lines.isEmpty ? nil : lines.joined(separator: "\n")
  }

  /// What Spotlight would put into its index. It can read whatever an installed app has an importer for: spreadsheets, slides, Pages, mails.
  private static func imported(_ file: URL) async -> String? {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/mdimport")
    process.arguments = ["-t", "-d3", file.path]
    let pipe = Pipe()
    (process.standardOutput, process.standardError) = (pipe, pipe)
    guard (try? process.run()) != nil else { return nil }
    let limit = Task {
      try await Task.sleep(for: .seconds(20))
      process.terminate()
    }
    defer { limit.cancel() }
    let data = await Task.detached { pipe.fileHandleForReading.readDataToEndOfFile() }.value
    return content(in: String(decoding: data, as: UTF8.self))
  }

  /// `kMDItemTextContent = "…";`, written the way property lists once were: "\n" for a new line, "\U00e4" for "ä".
  static func content(in output: String) -> String? {
    guard
      let key = output.range(of: "kMDItemTextContent\" = \"")
        ?? output.range(of: "kMDItemTextContent = \"")
    else { return nil }
    var text = ""
    var rest = output[key.upperBound...]
    while let character = rest.popFirst(), character != "\"" {
      guard character == "\\" else {
        text.append(character)
        continue
      }
      switch rest.popFirst() {
      case "n": text.append("\n")
      case "t": text.append("\t")
      case "r": text.append("\n")
      case "U":
        let digits = rest.prefix(4)
        rest = rest.dropFirst(4)
        guard var code = UInt32(digits, radix: 16) else { continue }
        // Two halves make one letter beyond the first 65,536.
        if (0xD800..<0xDC00).contains(code), rest.hasPrefix("\\U"),
          let low = UInt32(rest.dropFirst(2).prefix(4), radix: 16), (0xDC00..<0xE000).contains(low)
        {
          rest = rest.dropFirst(6)
          code = 0x10000 + (code - 0xD800) << 10 + (low - 0xDC00)
        }
        if let scalar = UnicodeScalar(code) { text.unicodeScalars.append(scalar) }
      case let other?: text.append(other)
      case nil: break
      }
    }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }
}

/// The words of a web page's source, without loading anything.
enum Markup {
  static func words(_ source: String) -> String {
    var text = source
    for pattern in [
      #"(?is)<(script|style|noscript|template|svg|head)\b.*?</\1\s*>"#, "(?s)<!--.*?-->",
    ] {
      text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
    }
    text = text.replacingOccurrences(
      of: #"(?i)<(br|/p|/div|/li|/h[1-6]|/tr|/section|/article|/blockquote)\b[^>]*>"#, with: "\n",
      options: .regularExpression)
    text = text.replacingOccurrences(
      of: #"(?i)</t[dh]\s*>"#, with: "\t", options: .regularExpression)
    text = text.replacingOccurrences(of: "(?s)<[^>]+>", with: "", options: .regularExpression)
    let names = [
      "&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'",
      "&auml;": "ä", "&ouml;": "ö", "&uuml;": "ü", "&szlig;": "ß", "&euro;": "€", "&ndash;": "–",
      "&mdash;": "—", "&hellip;": "…", "&amp;": "&",
    ]
    for (name, letter) in names.sorted(by: { $0.key > $1.key }) where name != "&amp;" {
      text = text.replacing(name, with: letter)
    }
    text = text.replacing("&amp;", with: "&")
    return text.split(separator: "\n", omittingEmptySubsequences: true)
      .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
      .joined(separator: "\n")
  }
}
