import AppKit
import WingsuitCore

/// Tells speech recognition what's on the screen, so "it prove" is "approve" while a card is open and a name
/// next to the pointer is written the way it's written there.
extension AppCoordinator {
  func expect(_ change: (inout SpokenContext) -> Void) {
    var context = spokenContext
    change(&context)
    guard context != spokenContext else { return }
    spokenContext = context
    let previous = telling
    telling = Task { [voice = dependencies.voice] in
      await previous?.value
      await voice.expect(context)
    }
  }

  /// Someone has begun to speak. By the end of the sentence this is long done.
  func lookForWords() {
    guard canWork else { return }
    Task { [weak self, accessibility = dependencies.accessibility] in
      guard let tree = try? await accessibility.snapshot(AXSnapshotOptions()) else { return }
      await self?.learnWords(from: tree)
    }
  }

  private func learnWords(from tree: AXSnapshot) async {
    let labels = tree.elements.filter { !$0.isSecure && !$0.label.isEmpty }
    let buttons = Self.distinct(
      labels.filter { $0.isPressable && $0.isEnabled && $0.label.count <= 40 }.map {
        // "Send (⌘Enter)" is called "Send".
        $0.label.replacing(/[(\[].*?[)\]]/, with: " ").trimmingCharacters(in: .whitespaces)
      }, limit: 150)
    let words = Self.distinct(
      labels.flatMap { element in
        element.label.prefix(300).split { !$0.isLetter && $0 != "-" }.map(String.init)
      }.filter { $0.count >= 4 && $0.first?.isUppercase == true }, limit: 400)
    var names: [String] = []
    var asked = 0
    for word in words where names.count < 80 {
      if dictionary[word] == nil {
        guard asked < 120 else { continue }
        asked += 1
        // In small bites, so nothing on screen stutters.
        if asked.isMultiple(of: 10) { await Task.yield() }
      }
      if !isCommon(word) { names.append(word) }
    }
    expect {
      $0.buttons = state.isDictating ? [] : buttons
      $0.names = names
    }
  }

  private static func distinct(_ words: [String], limit: Int) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    for word in words where !word.isEmpty && seen.insert(word).inserted {
      result.append(word)
      if result.count == limit { break }
    }
    return result
  }

  private func isCommon(_ word: String) -> Bool {
    if let known = dictionary[word] { return known }
    if dictionary.count > 5000 { dictionary = [:] }
    let answer = Self.isInDictionary(word)
    dictionary[word] = answer
    return answer
  }

  /// In English or German, whatever the Mac is set to.
  public static func isInDictionary(_ word: String) -> Bool {
    let checker = NSSpellChecker.shared
    return ["en", "de"].contains { language in
      checker.checkSpelling(
        of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0,
        wordCount: nil
      ).length == 0
    }
  }
}
