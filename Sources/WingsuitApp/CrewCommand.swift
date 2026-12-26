import AppKit
import Crew
import Foundation
import WingsuitCore

/// `--crew FOLDER "Build me …"`: leads a real project from the command line, with Codex and Claude, and prints what happens. For trying it out.
/// Without words it goes on with the last one there, `--tell "make it blue"` says something about it, `--open` shows it, and `--team` says who's there.
/// `--crew FOLDER --in PROJECT "Fix the login"` works on a project that's there already.
extension Array {
  fileprivate subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

enum CrewCommand {
  static let flag = "--crew"

  private struct Terminal: OwnerLine {
    func tell(_ news: OwnerNews) async {
      print("\nTO THE USER:", news.text, "\npicture:", news.picture ?? "none")
    }
    func ask(_ question: OwnerQuestion) async -> String? {
      print("\nASKED (nobody answers here):", question.text)
      return nil
    }
  }

  @MainActor static func run(_ arguments: [String]) -> Never {
    setlinebuf(stdout)
    guard !arguments.isEmpty else {
      print("usage: --crew FOLDER [\"what to build\" | --tell \"what to change\"]")
      exit(2)
    }
    NSApplication.shared.setActivationPolicy(.prohibited)
    let folder = URL(filePath: arguments[0]).standardizedFileURL
    Task {
      let foreman = Foreman(
        home: folder.appending(path: "store"), place: { folder.appending(path: "made") },
        owner: Terminal(), show: { print("OPENS", $0.absoluteString) })
      let start = Date()
      let changes = foreman.changes()
      do {
        if arguments[safe: 1] == "--photo", let page = arguments[safe: 2] {
          let isThere = await CameraTrial.shoot(
            page.hasPrefix("http") ? URL(string: page)! : URL(filePath: page),
            to: folder.appending(path: "picture.png"))
          print("photo:", isThere)
          exit(0)
        }
        if arguments.last == "--team" {
          for one in await foreman.team() {
            print(
              one.worker.name, one.isInstalled ? "is there" : "isn't there",
              one.used.map { "\($0) % used" } ?? "allowance unknown")
          }
          exit(0)
        }
        let project: CodingProject
        if arguments.count == 4, arguments[1] == "--in" {
          project = try await foreman.start(
            CodingOrder(goal: arguments[3], folder: arguments[2]))
        } else if arguments.count == 2, arguments.last != "--open" {
          project = try await foreman.start(CodingOrder(goal: arguments[1]))
        } else {
          guard let last = await foreman.projects().first else {
            throw CodingError.failed("There's no project yet.")
          }
          project = last
          if arguments.last == "--open" {
            try await foreman.open(last.id)
            foreman.close()
            exit(0)
          }
          if arguments.count > 2 {
            print(try await foreman.tell(last.id, arguments[2]))
          } else {
            await foreman.goOn(last.id)
          }
        }
        var last = ""
        for await now in changes where now.id == project.id {
          let line = "\(now.phase.rawValue) \(now.doneCount)/\(now.items.count) · \(now.status)"
          if line != last { print("\(Int(-start.timeIntervalSinceNow)) s  \(line)") }
          last = line
          if now.phase.isOver {
            for item in now.items {
              print(
                "  ", item.state.rawValue, item.worker?.name ?? "-", item.title, "tries:",
                item.attempts)
            }
            print("decided:", now.decisions, "\nopen:", now.openPoints, "\nfolder:", now.folder)
            break
          }
        }
        try? await Task.sleep(for: .seconds(1))
        exit(0)
      } catch {
        print("no:", (error as? CodingError)?.message ?? "\(error)")
        exit(1)
      }
    }
    NSApplication.shared.run()
    exit(0)
  }
}
