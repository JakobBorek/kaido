import WingsuitCore

/// Flattens a tree in reading order, within limits. Apps can have hundreds of thousands of elements,
/// and any of them can hang, so it always comes back in time with what it has.
struct TreeWalker<Source: ElementSource> {
  struct Result {
    var elements: [AXElement] = []
    var focusedID: AXElementID?
    var url: String?
    var isComplete = true
  }

  let source: Source
  let options: AXSnapshotOptions
  var now: () -> MonotonicTime = { .now() }

  func walk(_ roots: [Source.Ref], visible: ScreenRect?) -> Result {
    var result = Result()
    let deadline = now() + options.timeLimit
    let region = [visible, options.visibleRegion].compactMap { $0 }
      .reduce(nil as ScreenRect?) { $0 == nil ? $1 : $0?.intersection($1) ?? .zero }
    var stack = roots.reversed().map {
      (ref: $0, depth: 0, parent: nil as AXElementID?, clip: nil as ScreenRect?)
    }
    // A broken tree can contain itself.
    var seen: Set<Source.Ref> = []

    while let (ref, depth, parent, clip) = stack.popLast() {
      if result.elements.count >= options.maxElements || now() >= deadline {
        result.isComplete = false
        break
      }
      guard seen.insert(ref).inserted, let raw = source.read(ref) else { continue }
      if raw.role == "AXWebArea", let url = raw.url { result.url = result.url ?? url }

      let frame = raw.frame
      let isEmpty = frame?.isEmpty ?? true
      let isOutside =
        !isEmpty
        && [region, clip].contains { $0.map { !(frame?.intersects($0) ?? false) } ?? false }
      var next = parent
      if !isEmpty, !isOutside, let frame {
        let id = source.identifier(for: ref)
        // Apps report where a list's items would be without the list's edges. A click has to land on
        // the part that shows.
        let shown = clip.flatMap { frame.intersection($0) } ?? frame
        result.elements.append(
          AXElement(raw, id: id, frame: shown, depth: depth, parentID: parent))
        if raw.isFocused { result.focusedID = id }
        next = id
      }
      // What's scrolled out of a list stays out. Containers without a size may still hold visible
      // things, so those are searched.
      if isOutside { continue }
      if depth >= options.maxDepth {
        if !raw.children.isEmpty { result.isComplete = false }
        continue
      }
      var inner = clip
      if raw.role == "AXScrollArea", !isEmpty, let frame {
        inner = clip?.intersection(frame) ?? frame
      }
      for child in raw.children.reversed() { stack.append((child, depth + 1, next, inner)) }
    }
    return result
  }
}
