import Foundation
import WingsuitCore

/// What the workers are told. Each of them knows only this.
enum Briefs {
  static func plan(_ project: CodingProject, isNew: Bool, size hands: Int) -> String {
    """
    You lead a small team of programmers. Somebody who isn't at the computer has ordered this, in their own words:

    <order>
    \(project.goal)
    </order>

    \(isNew
      ? "The folder you're in is new and empty. Choose the simplest tools that make this really good, and that run on a Mac without an account or a key."
      : "It's about the project in this folder. Look at it first: what it is, how it's built and tested, how its code looks. Keep to that.")

    Split the work into pieces for programmers who work at the same time, up to \(hands) at once, each in a copy of the folder, without seeing each other.
    - The first piece sets up everything the others need: packages, the layout of the files, shared types, the look. The others come `after` it.
    - Pieces that run at the same time change different files. Two to eight pieces. Something small is one piece.
    - Each brief says everything its programmer has to know: what to build, in which files, the names the others rely on, how it looks and behaves, and what counts as done, with tests where they're worth it.
    - Where the order leaves something open, decide as a good designer would. Nobody can be asked. What the owner would want to know about it goes under `decisions`, six at most, in words somebody understands who has never programmed. What the programmers have to agree on, such as names, files, colours and shared types, goes under `rules`.
    - It has to be finished, not a demo: real content, empty and error states, good on a small screen too. No "lorem ipsum".
    - Facts nobody has given you, such as an address, prices, names or opening hours, are examples. Make them plausible, keep them together in one place where they're easy to replace, and say under `decisions` which ones they are. Never invent reviews, awards, customers or numbers that make somebody look good.
    - Never plan to publish, to push to a server, to buy anything or to create an account.

    Answer with exactly one JSON object and nothing else:
    {"title": "two or three words", "decisions": ["…"], "rules": ["…"], "items": [{"id": "a", "title": "three to six words", "brief": "…", "after": []}], "setup": ["npm install"], "checks": ["npm run build", "npm test"], "show": {"start": "npm run dev -- --port 4173", "url": "http://localhost:4173", "page": null}, "howToStart": "npm run dev"}
    `setup` makes a fresh copy ready. `checks` have to succeed in the end, without questions and without anything that goes on running. `show` is how a page of it can be opened to take its picture: a command and an address, or a `page` such as "index.html"; null when there's nothing to look at. `title` and `decisions` are in the language of the order.
    """
  }

  static func change(_ project: CodingProject, wishes: [String]) -> String {
    """
    You lead a small team of programmers. This is what they've been building in this folder:

    <order>
    \(project.goal)
    </order>

    Now whoever ordered it says:

    <wish>
    \(wishes.joined(separator: "\n"))
    </wish>

    Look at how it is now, and plan only what's needed for that. Pieces that can be done at the same time change different files. Each brief says everything its programmer has to know. Decide what's left open. Nobody can be asked. `decisions` is what the owner would want to know about it, in plain words, and `rules` what the programmers have to agree on.

    Answer with exactly one JSON object and nothing else:
    {"decisions": ["…"], "rules": ["…"], "items": [{"id": "a", "title": "three to six words", "brief": "…", "after": []}], "setup": null, "checks": null, "show": null, "howToStart": null}
    The last four stay null when they're still right: setup \(list(project.setup)), checks \(list(project.checks)).
    """
  }

  static func piece(
    _ item: CodingProject.Item, of project: CodingProject, isBegun: Bool
  ) -> String {
    let others = project.items.filter { $0.id != item.id && $0.state == .running }.map(\.title)
    return """
      You're one of several programmers. The folder you're in is your own copy of the project "\(project.title)". The order was:

      <order>
      \(project.goal)
      </order>
      \(project.decisions.isEmpty && project.rules.isEmpty ? "" : "\nDecided for everybody:\n" + bullets(project.decisions + project.rules))
      Your piece: \(item.title)

      \(item.brief)

      - \(others.isEmpty ? "Change only what your piece needs." : "Change only what your piece needs. At this moment others work on: \(others.joined(separator: "; ")).")
      - Don't commit, push or publish. Don't leave anything running. Your files are taken over when you're done.
      - Try out what you've made as well as you can here. When a package is missing, add it to the project's list of packages.
      - Nobody can answer questions. Decide yourself, in the simplest way that can still be changed later.
      \(isBegun ? "- Somebody has begun this and was cut off. Look at what's there already (git status, git diff) and finish it.\n" : "")
      When you're done, answer with exactly one JSON object: {"done": true, "what": "one sentence", "decisions": ["something the owner has to know and wouldn't expect, in plain words; mostly there's nothing"], "left": ["what's missing in your own piece, if anything"]}
      """
  }

  static func untangle(_ files: [String]) -> String {
    """
    Somebody else has changed the same lines meanwhile. Their work is in your folder now, and these files have conflict marks: \(files.joined(separator: ", ")). Put both together so that both do what they should, remove every mark, and see that it still works. Don't commit. Then answer with the same JSON object as before.
    """
  }

  static func review(
    _ project: CodingProject, picture: String?, phone: String? = nil, size: String
  ) -> String {
    """
    Somebody has ordered this:

    <order>
    \(project.goal)
    </order>

    Others have built it in the folder you're in (\(size.isEmpty ? "see its history" : size)). You judge it before the owner sees it. Read the code, and run what you can. \(project.checks.isEmpty ? "" : "These checks have passed: \(list(project.checks)).")
    \(picture.map { "A picture of the whole page: \($0) – look at it." } ?? "")\(phone.map { " And the same on a phone: \($0)." } ?? "")

    Would the owner be happy with it? Report only what has to be fixed: something from the order that's missing or doesn't work, a mistake that loses data or lets others in, something in the picture that's broken, unfinished or hard to read. No matters of taste, no further features. Six at most, the worst first. Find all of it in this one look: when something is wrong, look for the other places where the same is wrong, and put them into the same finding. Facts the order doesn't give have to be examples. That's right and needs no notes on the page itself. The owner is told about these: \(list(project.decisions)).\(asked(project))\(notes(project))

    Answer with exactly one JSON object and nothing else: {"verdict": "good" or "fix", "findings": [{"title": "three to six words", "detail": "what's wrong, where, and how it should be"}]}
    """
  }

  static func report(_ project: CodingProject) -> String {
    """
    This has been ordered:

    <order>
    \(project.goal)
    </order>

    It's finished, in the folder you're in. Tell the owner about it, who isn't a programmer and reads this on their phone. Use the language of the order. Nothing about branches, files or how it was made.\(project.openPoints.isEmpty ? "" : "\n\nThis is still open, and they have to know it. Put it under `open`, not into the summary:\n" + bullets(project.openPoints))

    These things were decided without asking them:
    \(bullets(project.decisions))
    Answer with exactly one JSON object and nothing else: {"summary": "two to four short sentences: what it is and what they can do with it now", "decisions": ["the ones of those that matter to them, five at most, one short plain sentence each, above all which facts are made up and have to be replaced, and where"], "open": ["what's still open, one plain sentence each; none if nothing is"], "howToStart": "the one command or the one file that opens it"}
    """
  }

  static let again =
    "That wasn't the JSON object I asked for. Send only that, with nothing before or after it."

  /// What was sent back before. Without that, one round asks for the opposite of the last.
  private static func asked(_ project: CodingProject) -> String {
    let fixes = project.items.filter { $0.isFix && $0.state == .done }.map(\.title)
    return fixes.isEmpty
      ? ""
      : " Already sent back and changed because of a review: \(list(fixes)). Don't ask for the opposite now."
  }
  private static func notes(_ project: CodingProject) -> String {
    project.notes.isEmpty
      ? ""
      : "\n\nSome programmers have left notes about what isn't finished. Most of it others have done since. See what's still true:\n"
        + bullets(project.notes)
  }

  private static func bullets(_ lines: [String]) -> String {
    lines.map { "- \($0)\n" }.joined()
  }
  private static func list(_ lines: [String]) -> String {
    lines.isEmpty ? "none" : lines.map { "`\($0)`" }.joined(separator: ", ")
  }
}

/// Reads the JSON object out of an answer, whatever stands around it.
enum Answer {
  static func object(in text: String) -> [String: JSONValue]? {
    var best: [String: JSONValue]?
    var at = text.startIndex
    while let open = text[at...].firstIndex(of: "{") {
      if let close = end(of: open, in: text),
        let value = try? JSONValue(parsing: String(text[open...close])).objectValue
      {
        if value.count > best?.count ?? 0 { best = value }
        at = text.index(after: close)
      } else {
        at = text.index(after: open)
      }
    }
    return best
  }

  /// The bracket that belongs to this one. Brackets inside a string don't count.
  private static func end(of open: String.Index, in text: String) -> String.Index? {
    var (depth, isInString, isEscaped) = (0, false, false)
    for index in text[open...].indices {
      let character = text[index]
      if isEscaped {
        isEscaped = false
      } else if isInString {
        if character == "\\" { isEscaped = true }
        if character == "\"" { isInString = false }
      } else if character == "\"" {
        isInString = true
      } else if character == "{" {
        depth += 1
      } else if character == "}" {
        depth -= 1
        if depth == 0 { return index }
      }
    }
    return nil
  }

  static func strings(_ value: JSONValue?) -> [String] {
    (value?.arrayValue ?? []).compactMap(\.stringValue)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
  }

  static func items(_ value: JSONValue?, isFix: Bool = false) -> [CodingProject.Item] {
    (value?.arrayValue ?? []).enumerated().compactMap { index, entry in
      guard let title = entry["title"]?.stringValue, let brief = entry["brief"]?.stringValue else {
        return nil
      }
      let id = entry["id"]?.stringValue ?? "\(index + 1)"
      return CodingProject.Item(
        id: id, title: title, brief: brief, after: strings(entry["after"]), isFix: isFix)
    }
  }

  static func showing(_ value: JSONValue?) -> CodingProject.Showing? {
    guard let value, value.objectValue != nil else { return nil }
    let showing = CodingProject.Showing(
      start: value["start"]?.stringValue, url: value["url"]?.stringValue,
      page: value["page"]?.stringValue)
    return showing.url == nil && showing.page == nil ? nil : showing
  }
}
