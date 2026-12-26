import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

/// "Data abroad" is behind "Travel": found once, and gone straight to the next time.
@Suite(.timeLimit(.minutes(1))) struct PlacesTests {
  private final class Memory: TaskRemembering {
    let known = Locked<[String: [String: [String]]]>([:])
    func keep(_ task: PastTask) async {}
    func recall(_ words: String, before: String?, limit: Int) async -> [PastTask] { [] }
    func all() async -> [PastTask] { [] }
    func forget(_ tasks: Set<UUID>?) async {}
    func warmUp() async {}
    func keep(_ names: [String], behind door: String, in app: String) async {
      known.update { $0[app, default: [:]][door] = names }
    }
    func places(in app: String, about words: String) async -> [AppPlaces.Door] {
      (known.value[app] ?? [:]).sorted { $0.key < $1.key }.map {
        AppPlaces.Door(name: $0.key, behind: $0.value)
      }
    }
  }

  private static func page(
    _ things: [(String, String)], app: String = "com.example.mobile", url: String? = nil
  ) -> AXSnapshot {
    let tabs = [("Row", "Usage"), ("Row", "Travel"), ("Row", "Contract")]
    return AXSnapshot(
      app: AppInfo(bundleID: app, name: "Mobile", pid: 100), windowTitle: "Mobile", url: url,
      elements: (tabs + things).enumerated().map { place, thing in
        let isField = thing.0 == "TextField"
        return AXElement(
          id: AXElementID(rawValue: "e\(place + 1)"), role: thing.0,
          label: isField ? "" : thing.1, placeholder: isField ? thing.1 : nil,
          frame: ScreenRect(x: 100, y: 60 + Double(place) * 30, width: 200, height: 24),
          isPressable: thing.0 != "StaticText")
      })
  }
  private static let usage = page([("StaticText", "12 GB left"), ("Button", "Buy more")])
  private static let travel = page([
    ("StaticText", "You're at home"), ("Switch", "Data abroad"), ("PopUpButton", "Zone"),
    ("TextField", "Country"), ("Button", "Tom Novak, Invoice, 17:10"), ("Button", "4711 0815"),
  ])

  @Test func whatShowsUpBehindATab() throws {
    let door = try #require(Self.usage.elements.first { $0.label == "Travel" })
    #expect(
      AppPlaces.behind(door, before: Self.usage, after: Self.travel)
        == ["Data abroad", "Zone", "Country"], "controls, and nobody's mail or number")
    #expect(AppPlaces.behind(door, before: Self.usage, after: Self.usage) == nil)
    let elsewhere = Self.page([("Button", "Other")], app: "com.example.other")
    #expect(AppPlaces.behind(door, before: Self.usage, after: elsewhere) == nil)
    // "Send" is gone once it's sent. That was no tab.
    var gone = Self.travel
    gone.elements.removeAll { $0.label == "Travel" }
    #expect(AppPlaces.behind(door, before: Self.usage, after: gone) == nil)
    var box = door
    box.role = "Switch"
    #expect(AppPlaces.behind(box, before: Self.usage, after: Self.travel) == nil)
  }

  /// The trained model knows exactly this form.
  @Test func theLineAboutThem() {
    let known = [
      AppPlaces.Door(name: "Travel", behind: ["Data abroad", "Zone"]),
      AppPlaces.Door(name: "Gone", behind: ["Nothing"]),
      AppPlaces.Door(name: "Contract", behind: ["Change \"plan\"; now", "Buy more"]),
    ]
    #expect(
      AppPlaces.line(known, on: Self.usage, most: 5)
        == #"seen in this app before: "Travel" has Data abroad, Zone; "Contract" has Change plan now"#,
      "without what can be seen anyway, and only for doors that are there")
    #expect(AppPlaces.line(Array(known.prefix(1)), on: Self.travel, most: 5) == nil)
    #expect(AppPlaces.line([], on: Self.usage, most: 5) == nil)
    #expect(
      AppPlaces.line(known, on: Self.usage, most: 1)
        == #"seen in this app before: "Travel" has Data abroad, Zone"#)
  }

  @Test func aWebPageBelongsToItsSite() {
    let page = Self.page([], app: "com.apple.Safari", url: "https://mail.example.org/inbox?x=1")
    #expect(AppPlaces.key(page) == "mail.example.org")
    #expect(AppPlaces.key(Self.usage) == "com.example.mobile")
  }

  @Test func foundInOneTaskAndKnownInTheNext() async throws {
    let memory = Memory()
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, snapshot: Self.usage, adjust: { $0.past = memory })
    let task = await rig.run("look around")
    let first = await provider.next()
    #expect(!first.request.context.contains("seen in this app before"))
    first.call(.axPress("e2"))
    await rig.wait("pressing") { rig.tools["ax_press"]?.runs.value.count == 1 }
    rig.accessibility.tree.value = Self.travel
    first.finish()
    let second = await provider.next()
    #expect(!second.request.context.contains("seen in this app before"), "it's open right now")
    #expect(
      memory.known.value == ["com.example.mobile": ["Travel": ["Data abroad", "Zone", "Country"]]])
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)

    rig.accessibility.tree.value = Self.usage
    let next = await rig.run("I'm flying to Japan")
    let third = await provider.next()
    #expect(
      third.request.context.contains(
        "seen in this app before: \"Travel\" has Data abroad, Zone, Country\n"))
    third.call(.type("a"))
    third.finish()
    let fourth = await provider.next()
    #expect(!fourth.request.context.contains("seen in this app before"), "once is enough")
    fourth.call(.done)
    fourth.finish()
    await rig.waitForEnd(of: next)
  }
}
