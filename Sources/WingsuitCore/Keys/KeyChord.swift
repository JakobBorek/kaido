import Foundation

/// A key as its name describes it, before any layout is involved.
package enum NamedKey: Sendable, Hashable {
  case modifiers([ModifierKey])
  /// A key without a character, such as Return or F5.
  case key(UInt16)
  /// A key that brings its own modifiers, such as X11's `ISO_Left_Tab`.
  case combination([ModifierKey], UInt16)
  case keypad(UInt16, Character)
  /// Any key with a character. The layout says where it is.
  case character(Character)
  case media(MediaKey)
}

/// A key or combination in xdotool style: `Return`, `ctrl+s`, `super+shift+4` (§4).
///
/// Only the documented form is accepted: names joined by `+`. A looser reading would let a
/// combination through that the review rules didn't recognize.
package struct KeyChord: Sendable, Hashable {
  /// In the order given, without repetitions.
  package var modifiers: [ModifierKey] = []
  /// Everything else. Usually one key; games use two, as in `w+d`.
  package var keys: [NamedKey] = []

  package init(_ chord: String) throws(ActuationError) {
    for name in Self.names(in: chord) {
      guard let key = KeyNames.key(named: name) else {
        throw .unknownKey(name.isEmpty ? chord : name)
      }
      switch key {
      case .modifiers(let held): add(held)
      case .combination(let held, let code):
        add(held)
        keys.append(.key(code))
      default: keys.append(key)
      }
    }
  }

  private mutating func add(_ held: [ModifierKey]) {
    for key in held where !modifiers.contains(where: { $0.modifier == key.modifier }) {
      modifiers.append(key)
    }
  }

  private static func names(in chord: String) -> [String] {
    // A space alone is the space bar, and surrounding spaces mean nothing.
    if !chord.isEmpty, chord.allSatisfy({ $0 == " " }) { return ["space"] }
    var names = chord.split(separator: "+", omittingEmptySubsequences: false)
      .map { $0.trimmingCharacters(in: .whitespaces) }
    // "+" joins the names and is a key too: `+` alone, or at the end as in `super++`.
    if names.count >= 2, names.suffix(2) == ["", ""] {
      names.removeLast(2)
      names.append("plus")
    }
    return names
  }

  /// The modifiers of the whole combination.
  package var held: KeyModifiers { modifiers.reduce(into: []) { $0.formUnion($1.modifier) } }

  /// Whether pressing it puts something into a text field: characters, and pasting.
  package var entersText: Bool {
    keys.contains { key in
      switch key {
      case .character(let character):
        held.isDisjoint(with: .shortcut)
          || (held.contains(.command) && character.lowercased() == "v")
      case .keypad: held.isDisjoint(with: .shortcut)
      default: false
      }
    }
  }
}
