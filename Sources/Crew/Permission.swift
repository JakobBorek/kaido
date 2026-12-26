import Foundation
import WingsuitCore

/// Codex and Claude decide nearly everything with their own safety checks. What they still ask about goes to the user, and nobody waits forever.
enum Permission {
  static func decide(job: String, question: String, owner: any OwnerLine) async -> Bool {
    if isNeverAllowed(question) { return false }
    let who = CodingWorker.allCases.first { job.hasPrefix($0.rawValue) }?.name ?? "A worker"
    let what = question.replacing("\n", with: " ").prefix(400)
    let answer = await owner.ask(
      OwnerQuestion(text: "\(who) wants to do this for your project:\n\n\(what)\n\nAllow it?"))
    return answer == "Yes"
  }

  /// Not even with a yes: it reaches beyond the project, or it can't be undone.
  static func isNeverAllowed(_ question: String) -> Bool {
    question.lowercased().firstMatch(
      of:
        /\bsudo\b|rm\s+-[a-z]*[rf][a-z]*\s+["']?(\/|~|\$home)\/?\*?["']?(\s|$)|git\s+push|npm\s+publish|(curl|wget)[^|]*\|\s*(ba|z)?sh|security\s+(find|dump|export)|\.ssh\/|diskutil|mkfs|csrutil|spctl/
    ) != nil
  }
}
