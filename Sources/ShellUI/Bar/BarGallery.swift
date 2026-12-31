import AppKit
import SwiftUI
import WingsuitCore

/// Every state of the bar, orb, status line and chips. All of it is the real panel, with made-up
/// data.
enum BarGallery {
  static let scenes: [GalleryScene] =
    phases + field + speech + chips + placement + accessibility + details

  // MARK: Phases

  private static let phases: [GalleryScene] = [
    bar("bar-idle") { _ in },
    bar("bar-listening") { state in
      state.isListening = true
      state.micLevel = 0.7
    },
    bar("bar-loud-music") { state in
      state.isListening = true
      state.isOverMusic = true
      state.shortcutName = "⌥↑"
    },
    bar("bar-on-call") { state in
      state.isListening = true
      state.isOnCall = true
    },
    bar("bar-thinking") { state in state.tasks = [task("Find a hotel", .thinking, step: 1)] },
    bar("bar-acting") { state in
      state.tasks = [task("Open Safari", .acting, status: "Opening Safari", step: 3)]
    },
    bar("bar-paused") { state in
      state.tasks = [task("Open Safari", .paused(.userPaused), step: 3)]
    },
    bar("bar-you-have-the-mouse") { state in
      state.tasks = [task("Open Safari", .paused(.userTookOver), step: 3)]
    },
    bar("bar-review") { state in
      let request = ReviewRequest(
        taskID: TaskID(), summary: "Send the message to Anna", kind: .send,
        targetDescription: "Send", source: .model)
      state.tasks = [task("Reply to Anna", .needsReview(request), step: 5)]
    },
    bar("bar-finished") { state in
      state.tasks = [task("Open Safari", .finished(summary: "Safari is open"))]
    },
    bar("bar-question") { state in
      let item = task("Attach the file", .paused(.waitingForAnswer("Which file?")), step: 4)
      state.tasks = [item]
      state.question = PendingQuestion(task: item.id, text: "Which of the two files?")
      state.isListening = true
    },
    bar("bar-muted") { state in
      state.isListening = true
      state.isMuted = true
    },
    bar("bar-steps") { state in
      let item = task("Look up my usage", .acting, status: "Reading the page", step: 4)
      state.isListening = true
      state.tasks = [item]
      for (index, words) in ["Opening Claude", "Clicking Settings", "Clicking Usage"].enumerated() {
        var record = ActionRecord(
          id: "\(index)", toolName: "ax_press", summary: words, startedAt: .now())
        record.outcome = .succeeded
        state.apply(.actionFinished(item.id, record))
      }
    },
    bar("bar-dictating-place") { state in
      state.isListening = true
      state.isDictating = true
      state.dictationPlace = "the prompt box"
      state.dictated = "Make the button blue and move it"
    },
    bar("bar-recording") { state in
      state.isRecording = true
      state.tasks = [task("Sort the photos", .acting, status: "Moving photos", step: 12)]
    },
  ]

  // MARK: Field

  private static let field: [GalleryScene] = [
    bar("bar-typing", types: true) { state in
      state.inputMode = .typing
      state.draft = "Open Calculator and add 2 and 2"
    },
    bar("bar-typing-empty", types: true) { state in state.inputMode = .typing },
    bar("bar-draft-4-lines") { state in state.draft = words(38) },
    bar("bar-draft-scrolls", types: true) { state in state.draft = words(90) },
    bar("bar-draft-while-acting") { state in
      state.draft = "and then make the window full screen"
      state.tasks = [task("Open Safari", .acting, status: "Opening Safari", step: 3)]
    },
  ]

  // MARK: Speech

  private static let speech: [GalleryScene] = [
    bar("bar-transcript") { state in
      hear("Open Safari and find a quiet", "hotel in Lisbon", in: state)
    },
    bar("bar-dictating") { state in
      state.isListening = true
      state.isDictating = true
      state.dictated =
        "Dear Anna,\nthank you so much for the lovely dinner. Where is the video from yesterday? I told"
    },
    bar("bar-dictating-begins") { state in
      state.isListening = true
      state.isDictating = true
    },
    bar("bar-transcript-long") { state in hear(words(48), "and one more", in: state) },
  ]

  // MARK: Chips

  private static let chips: [GalleryScene] = [
    bar("bar-chips") { state in
      let first = task(
        "Compare hotel prices", .acting, status: "Reading prices", step: 8, app: "Safari")
      let request = ReviewRequest(
        taskID: TaskID(), summary: "Send", kind: .send, targetDescription: "Send", source: .model)
      state.tasks = [
        first, task("Reply to Anna", .needsReview(request), app: "mail"),
        task("Sort the photos", .paused(.userPaused), app: "Photos"),
      ]
      state.focusedTaskID = first.id
    },
    bar("bar-chips-project") { state in
      var project = CodingProject(
        goal: "", title: "Water reminder", folder: "", phase: .building, status: "Codex: Chart")
      project.items = (1...5).map {
        .init(id: "\($0)", title: "", brief: "", state: $0 < 4 ? .done : .open)
      }
      state.projects = [project]
      state.tasks = [task("Reply to Anna", .acting, status: "Typing in Message", step: 5)]
    },
    bar("bar-chips-timer") { state in
      state.isListening = true
      state.countdowns = [
        Countdown(title: "Pasta", endsAt: Date(timeIntervalSinceNow: 581)),
        Countdown(endsAt: Date(timeIntervalSinceNow: 3725)),
      ]
    },
    bar("bar-chips-many") { state in
      state.tasks = [
        task("Compare hotel prices", .thinking, app: "Safari"),
        task("Reply to Anna", .queued, app: "mail"),
        task("Sort all the holiday photos", .paused(.userPaused), app: "Photos"),
        task("Rename the scans", .acting, app: "finder"),
        task("Internationalization", .acting, app: "TextEdit"),
        task("Plan the week", .acting, status: "Adding events", step: 2, app: "iCal"),
      ]
    },
  ]

  // MARK: Placement

  private static let placement: [GalleryScene] = [
    bar("bar-on-white", backdrop: .white) { state in
      state.tasks = [task("Open Safari", .acting, status: "Opening Safari", step: 3)]
    },
    bar("bar-on-black", backdrop: .black) { state in
      state.tasks = [task("Open Safari", .acting, status: "Opening Safari", step: 3)]
    },
    bar("bar-on-white-draft", backdrop: .white) { state in
      state.draft = "Open Calculator and add 2 and 2"
    },
    bar("bar-on-black-draft", backdrop: .black) { state in
      state.draft = "Open Calculator and add 2 and 2"
    },
    bar("bar-status-long") { state in
      state.tasks = [
        task(
          "Export",
          .failed(
            "Pages stopped responding while the document was being exported to the "
              + "shared folder, so nothing was saved. Open it again and try once more."))
      ]
    },
  ]

  // MARK: Accessibility

  private static let accessibility: [GalleryScene] = [
    bar("bar-type-xxxlarge", typeSize: .xxxLarge, fill: everything),
    bar("bar-type-accessibility3", height: 640, typeSize: .accessibility3, fill: everything),
    bar("bar-type-accessibility5", height: 760, typeSize: .accessibility5, fill: everything),
    bar("bar-type-accessibility5-idle", typeSize: .accessibility5) { _ in },
    bar("bar-type-xsmall", typeSize: .xSmall, fill: everything),
    bar(
      "bar-reduce-transparency", preferences: DisplayPreferences(reduceTransparency: true),
      fill: everything),
    bar(
      "bar-increase-contrast", preferences: DisplayPreferences(increaseContrast: true),
      fill: everything),
    bar(
      "bar-contrast-and-solid",
      preferences: DisplayPreferences(reduceTransparency: true, increaseContrast: true),
      fill: everything),
    bar("bar-reduce-motion", preferences: DisplayPreferences(reduceMotion: true), fill: everything),
    GalleryScene(id: "bar-keyboard-focus") { stage in
      let controller = present(on: stage) { state in
        state.tasks = [task("Open Safari", .acting, status: "Opening Safari", step: 3)]
      }
      controller.model.focus(on: .pause)
    },
  ]

  @MainActor private static func everything(_ state: ShellState) {
    let first = task("Compare hotel prices", .acting, status: "Reading prices", step: 8)
    state.tasks = [first, task("Reply to Anna", .paused(.userPaused), app: "mail")]
    state.focusedTaskID = first.id
    state.draft = "Then put the cheapest three into a table and send it to Anna"
  }

  // MARK: Details

  private static let details: [GalleryScene] = [
    GalleryScene(id: "bar-orb-sheet", size: CGSize(width: 900, height: 260)) {
      HStack(spacing: 36) {
        ForEach(ShellPhase.allCases, id: \.self) { phase in
          VStack(spacing: 30) {
            OrbView(phase: phase, level: 0.75, isActive: true, size: 72)
            OrbView(phase: phase, level: 0.75, isActive: true)
          }
        }
      }
      .padding(44)
      .glassEffect(.regular, in: .rect(cornerRadius: DesignTokens.Radius.bar))
      .padding(40)
    },
    bar("bar-answer", height: 420) { state in
      state.isListening = true
      state.reply = Reply(
        text: """
          I'm good, thanks! Here are two trains to Vienna:
          | Leaves | Arrives | Changes |
          | --- | --- | --- |
          | 08:15 | 12:45 | Direct |
          | 09:10 | 14:02 | 1 |

          The first one is **faster**. Should I open the booking page?
          """, isFinal: true)
    },
    bar("bar-answer-short") { state in
      state.reply = Reply(text: "Hi! I'm good, thanks. What can I do for you?", isFinal: true)
    },
    bar("bar-you-speak") { state in
      state.showsOwnWords = true
      state.isListening = true
      state.micLevel = 0.6
      hear("How long does the train to", "Vienna take", in: state)
    },
    bar("bar-you-asked") { state in
      state.isListening = true
      state.showsOwnWords = true
      state.said = "How long does the train to Vienna take?"
      state.tasks = [task("Train to Vienna", .thinking, step: 1)]
      state.focusedTaskID = state.tasks.first?.id
    },
    bar("bar-you-got-it") { state in
      state.isListening = true
      state.showsOwnWords = true
      state.said = "How long does the train to Vienna take?"
      state.reply = Reply(text: "**4 hours 30 minutes**, direct. The next one leaves at 08:15.")
    },
    bar("bar-problem") { state in
      state.problem = "Allow microphone access in Settings to use voice."
    },
    bar("bar-low", height: 420) { state in
      state.spot = BarSpot(x: 0.5, y: 0.88)
      let item = task("Attach the file", .paused(.waitingForAnswer("Which file?")), step: 4)
      state.tasks = [item]
      state.question = PendingQuestion(task: item.id, text: "Which of the two files?")
      state.isListening = true
    },
    bar("bar-low-left", height: 420) { state in
      state.spot = BarSpot(x: 0.05, y: 0.8)
      state.reply = Reply(text: "The meeting is at 3 pm in the small room.", isFinal: true)
    },
    bar("bar-middle-right", height: 420) { state in
      state.spot = BarSpot(x: 0.95, y: 0.4)
      state.tasks = [task("Open Safari", .acting, status: "Opening Safari", step: 3)]
    },
    // Every box belongs under the middle of the drop. Only at the edge it moves aside, as far as it has to.
    bar("bar-under-corner", height: 200) { state in
      state.corner = .topLeft
      state.reply = Reply(text: "I’m doing well, thanks for asking! How are you?", isFinal: true)
    },
    bar("bar-under-near", height: 200) { state in
      state.spot = BarSpot(x: 0.13, y: 0.25)
      state.reply = Reply(text: "I’m doing well, thanks for asking! How are you?", isFinal: true)
    },
    bar("bar-under-free", height: 200) { state in
      state.spot = BarSpot(x: 0.22, y: 0.25)
      state.reply = Reply(text: "I’m doing well, thanks for asking! How are you?", isFinal: true)
    },
    bar("bar-under-right", height: 200) { state in
      state.spot = BarSpot(x: 0.8, y: 0.25)
      state.reply = Reply(text: "I’m doing well, thanks for asking! How are you?", isFinal: true)
    },
    bar("bar-under-word", height: 200) { state in
      state.corner = .topLeft
      state.isListening = true
    },
    bar("bar-under-task", height: 200) { state in
      state.spot = BarSpot(x: 0.2, y: 0.25)
      state.tasks = [task("Open Safari", .acting, status: "Opening Safari", step: 3)]
    },
    hovered("bar-hover") { _ in },
    hovered("bar-hover-muted") { state in
      state.isListening = true
      state.isMuted = true
    },
    hovered("bar-hover-acting") { state in
      state.tasks = [task("Open Safari", .acting, status: "Opening Safari", step: 3)]
    },
    hovered("bar-hover-left") { state in state.corner = .topLeft },
    hovered("bar-hover-right") { state in state.corner = .topRight },
    // The light on its way from left to right.
    GalleryScene(id: "bar-glimmer", size: CGSize(width: 520, height: 300)) {
      VStack(alignment: .leading, spacing: 14) {
        ForEach([0.1, 0.3, 0.5, 0.7, 0.9], id: \.self) { place in
          Glimmer(text: "Searching for chill music", isMoving: true, fixed: place)
        }
      }
      .font(.title3).padding(40).background(.black)
    },
    // The same words typed and heard: the lines have to match.
    GalleryScene(id: "bar-field-metrics", size: CGSize(width: 900, height: 420)) {
      let model = BarModel(state: ShellState(), actions: ShellActions())
      let metrics = BarMetrics()
      VStack(alignment: .leading, spacing: 16) {
        ForEach([words(16), words(9)], id: \.self) { text in
          DraftField(model: model, text: text, metrics: metrics).frame(width: 360)
            .background(.white.opacity(0.4))
          LiveTranscript(
            update: TranscriptUpdate(utterance: 1, stableText: text), metrics: metrics
          )
          .frame(width: 360)
          .background(.white.opacity(0.4))
        }
      }
      .padding(40)
    },
  ]

  // MARK: Setup

  /// With the buttons that the pointer brings out, and the bar without it above.
  private static func hovered(
    _ id: String, fill: @escaping @MainActor @Sendable (ShellState) -> Void
  ) -> GalleryScene {
    GalleryScene(id: id, size: CGSize(width: 620, height: 300)) {
      let state = ShellState()
      state.isVisible = true
      fill(state)
      let model = BarModel(state: state, actions: ShellActions())
      return VStack(spacing: 0) {
        BarView(model: model, width: 420).frame(height: 140)
        BarView(model: model, width: 420, isHovered: true).frame(height: 140)
      }
    }
  }

  private static func words(_ count: Int) -> String {
    let text = """
      Open the spreadsheet with the hotel prices, copy the three cheapest ones into a new note, add \
      a link to each of them and tell me which one is closest to the station, because I don't want \
      to carry my suitcase far. Then check the trains for Friday evening and
      """.split(separator: " ")
    return (0..<count).map { String(text[$0 % text.count]) }.joined(separator: " ")
  }

  private static func task(
    _ title: String, _ state: TaskState, status: String = "", step: Int = 0, app: String? = nil
  ) -> TaskSnapshot {
    TaskSnapshot(
      title: title, request: title, state: state, statusLine: status, step: step,
      app: app.map { AppInfo(bundleID: "com.apple.\($0)", name: $0.capitalized) })
  }

  @MainActor private static func hear(_ stable: String, _ volatile: String, in state: ShellState) {
    state.isListening = true
    state.micLevel = 0.5
    // Twice, because only confirmed words are shown.
    for _ in 0..<2 {
      state.apply(
        .voice(
          .transcript(.init(utterance: 1, stableText: stable, volatileText: volatile))))
    }
  }

  private static func bar(
    _ id: String, height: CGFloat = 340, types: Bool = false, backdrop: Color? = nil,
    typeSize: DynamicTypeSize = .large, preferences: DisplayPreferences? = nil,
    fill: @escaping @MainActor @Sendable (ShellState) -> Void
  ) -> GalleryScene {
    GalleryScene(
      id: id, size: CGSize(width: 900, height: height),
      settle: .milliseconds(backdrop == nil ? 900 : 1800)
    ) {
      stage in
      if let backdrop {
        stage.show(
          backdrop.frame(width: stage.region.width, height: stage.region.height), at: .zero)
      }
      let controller = present(
        on: stage, typeSize: typeSize, preferences: preferences, fill: fill)
      if types { controller.model.beginTyping() }
    }
  }

  /// The controllers on stage. A panel lives only as long as its controller.
  @MainActor private static var onStage: [BarPanelController] = []

  @MainActor @discardableResult
  private static func present(
    on stage: any GalleryStage, typeSize: DynamicTypeSize = .large,
    preferences: DisplayPreferences? = nil, fill: (ShellState) -> Void
  ) -> BarPanelController {
    let state = ShellState()
    fill(state)
    let controller = BarPanelController(state: state, actions: ShellActions())
    controller.showOnStage(stage, typeSize: typeSize, preferences: preferences)
    onStage = [controller]
    return controller
  }
}
