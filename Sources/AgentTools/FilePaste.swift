import AppKit
import Synchronization
import WingsuitCore

/// Retain the exact order, UTI and bytes of every representation. Materialize promised data
/// before clearing anything. An unreadable representation makes the entire transaction unsafe.
@MainActor
struct ClipboardSnapshot: Equatable {
  struct Representation: Equatable {
    let type: NSPasteboard.PasteboardType
    let bytes: Data
  }
  let items: [[Representation]]

  init(_ board: NSPasteboard) throws {
    let revision = board.changeCount
    let source = board.pasteboardItems ?? []
    guard !source.isEmpty || board.types?.isEmpty != false else { throw FileFailure.clipboard }
    items = try source.map { item in
      guard !item.types.isEmpty else { throw FileFailure.clipboard }
      return try item.types.map { type in
        guard let data = item.data(forType: type) else { throw FileFailure.clipboard }
        return Representation(type: type, bytes: data)
      }
    }
    guard board.changeCount == revision else { throw FileFailure.clipboard }
  }

  func copies() throws -> [NSPasteboardItem] {
    try items.map { representations in
      let item = NSPasteboardItem()
      for representation in representations {
        guard item.setData(representation.bytes, forType: representation.type) else {
          throw FileFailure.clipboard
        }
      }
      return item
    }
  }
}

/// Let the receiving process ask for the file URL before restoring the board, even at Fast speed.
/// The immutable URL and the locked flag are safe on the pasteboard service's callback thread.
private final class OfferedFile: NSObject, NSPasteboardItemDataProvider, Sendable {
  let value: String
  private let provided = Mutex(false)
  var requested: Bool { provided.withLock { $0 } }

  init(_ url: URL) { value = url.absoluteString }

  func pasteboard(
    _ pasteboard: NSPasteboard?, item: NSPasteboardItem,
    provideDataForType type: NSPasteboard.PasteboardType
  ) {
    if item.setString(value, forType: type) {
      provided.withLock { $0 = true }
    }
  }
}

@MainActor
enum FilePaste {
  private static var busy = Set<NSPasteboard.Name>()

  static func run(
    _ url: URL, on board: NSPasteboard,
    send: @MainActor () async throws -> Void
  ) async throws {
    try Task.checkCancellation()
    guard busy.insert(board.name).inserted else { throw FileFailure.clipboard }
    defer { busy.remove(board.name) }
    guard board.accessBehavior != .alwaysDeny && board.accessBehavior != .ask else {
      throw FileFailure.clipboard
    }
    let initial = board.changeCount
    let saved = try ClipboardSnapshot(board)
    let copies = try saved.copies()
    let item = NSPasteboardItem()
    let file = OfferedFile(url)
    guard item.setDataProvider(file, forTypes: [.fileURL]),
      board.changeCount == initial
    else { throw FileFailure.clipboard }
    try Task.checkCancellation()
    board.prepareForNewContents(with: .currentHostOnly)
    let wrote = board.writeObjects([item])
    let revision = board.changeCount
    var failure: (any Error)?
    do {
      guard wrote else { throw FileFailure.clipboard }
      try await send()
      let until = ContinuousClock.now.advanced(by: .seconds(1))
      while !file.requested && board.changeCount == revision && ContinuousClock.now < until {
        try await Task.sleep(for: .milliseconds(10))
      }
      try Task.checkCancellation()
      guard file.requested else { throw FileFailure.paste }
    } catch { failure = error }

    // A copy from another app always wins, including during cancellation or takeover.
    if board.changeCount == revision {
      board.prepareForNewContents(with: .currentHostOnly)
      guard copies.isEmpty || board.writeObjects(copies), try ClipboardSnapshot(board) == saved
      else {
        throw FileFailure.clipboard
      }
    }
    if let failure { throw failure }
  }
}
