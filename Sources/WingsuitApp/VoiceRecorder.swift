#if DEBUG
  import AppKit
  import SwiftUI
  import Voice
  import WingsuitCore

  /// `--record-voice FOLDER`: ten sentences read out loud, for the voice test (`scripts/hear_test.sh`). A computer voice speaks
  /// evenly and right into the microphone, and a person doesn't. The recordings stay in FOLDER, outside the project, and
  /// `scripts/hear_test.sh --forget` deletes them. Only in test builds, and only when somebody presses Space.
  enum VoiceRecorder {
    static let flag = "--record-voice"

    struct Line: Codable, Sendable {
      var id: String
      var language: String
      var hint: String
      /// Three dots are a pause to think.
      var text: String
      var isDictation = false
    }

    static let lines = [
      Line(
        id: "quiet-start", language: "en",
        hint: "Begin very softly, as if to yourself, and get louder towards the end.",
        text: "Can you please click on that one"),
      Line(
        id: "loud-start", language: "en", hint: "Begin loudly and get quieter towards the end.",
        text: "Open my downloads and show me the newest file"),
      Line(
        id: "at-once", language: "en", hint: "Start speaking in the same moment you press Space.",
        text: "What’s on my calendar tomorrow"),
      Line(
        id: "anna", language: "en", hint: "At the dots, stop and think for a second or two.",
        text: "Open Mail, and then … find the last one from Anna and reply that I’m late"),
      Line(
        id: "correction", language: "en", hint: "The way you’d really say it.",
        text: "Open Safari, no wait, open Chrome"),
      Line(
        id: "three-steps", language: "en", hint: "Three steps. Think for a second at the dots.",
        text:
          "Go to my downloads and find the newest PDF … then rename it to invoice December … and after that move it into the folder called taxes"
      ),
      Line(
        id: "leise", language: "de", hint: "Auf Deutsch, am Anfang ganz leise.",
        text: "Kannst du bitte mal auf das da klicken"),
      Line(
        id: "drei-schritte", language: "de", hint: "Auf Deutsch. Bei den Punkten kurz nachdenken.",
        text:
          "Öffne den Kalender … trag für Freitag um drei ein Treffen mit Lena ein … und schreib ihr danach, dass ich mich freue"
      ),
      Line(
        id: "short", language: "en", hint: "Short, the way you always say it.", text: "Click send"),
      Line(
        id: "dictation", language: "en",
        hint: "A text to dictate, about a minute. Take your time at the dots.",
        text: """
          Hi Anna, thank you for your message. I’ve thought about the trip … and I think we should take the train on Thursday \
          morning. It’s a bit slower than flying, but we can work on the way, and nobody has to get up at four. … I’ll book two \
          seats by the window. … Could you ask Tom whether he wants to come along? He said he’d be free from the eleventh … but \
          I’m not sure he meant this month. … One more thing: the hotel needs our names and the time we arrive, so please send me \
          your name exactly as it’s written in your passport. … I’m looking forward to it. See you on Wednesday.
          """, isDictation: true),
    ]

    static let learnFlag = "--learn-voice"

    /// What Settings, Voice does with six sentences, with these recordings: from then on only this voice counts.
    static func learn(_ folder: String?) -> Never {
      setlinebuf(stdout)
      Task {
        let place = URL(filePath: folder ?? "", directoryHint: .isDirectory)
        let files =
          (try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil))
          ?? []
        var recordings: [[Float]] = []
        for file in files where file.pathExtension == "wav" {
          guard let wave = try? Data(contentsOf: file),
            let note = try? JSONDecoder().decode(
              Note.self,
              from: Data(contentsOf: file.deletingPathExtension().appendingPathExtension("json")))
          else { continue }
          let samples = wave.dropFirst(44).withUnsafeBytes { raw in
            Array(
              UnsafeRawBufferPointer(rebasing: raw[0..<(raw.count / 4 * 4)]).bindMemory(
                to: Float.self))
          }
          // Without the click of the key at both ends.
          recordings.append(
            Array(samples.dropFirst(Int(note.pressed * 16_000) + 3200).dropLast(9600)))
        }
        do {
          guard let voice = try await VoiceTeacher.learn(from: recordings, with: OwnVoice()) else {
            print("too few recordings: \(recordings.count)")
            exit(1)
          }
          UserDefaultsSettingsStore().update {
            ($0.voiceProfile, $0.hearsOnlyOwnVoice) = (voice, true)
          }
          UserDefaults.standard.synchronize()
          print("learned from \(recordings.count) recordings, \(voice.count) numbers")
          exit(0)
        } catch {
          print("failed: \(error)")
          exit(1)
        }
      }
      RunLoop.main.run()
      exit(0)
    }

    /// Beside each recording.
    struct Note: Codable {
      var line: Line
      /// When Space was pressed, in seconds after the first sample.
      var pressed: Double
    }

    @MainActor static func run(_ folder: String?) -> Never {
      setlinebuf(stdout)
      let app = NSApplication.shared
      app.setActivationPolicy(.regular)
      let model = Model(
        folder: URL(
          filePath: folder ?? NSTemporaryDirectory() + "voice-test", directoryHint: .isDirectory))
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 720, height: 460), styleMask: [.titled, .closable],
        backing: .buffered, defer: false)
      window.title = "Ten sentences for the voice test"
      window.contentView = NSHostingView(rootView: Page(model: model))
      window.isReleasedWhenClosed = false
      window.center()
      window.makeKeyAndOrderFront(nil)
      app.activate()
      let closing = NotificationCenter.default.addObserver(
        forName: NSWindow.willCloseNotification, object: window, queue: .main
      ) { _ in
        print("closed")
        exit(0)
      }
      let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
        guard !event.isARepeat, event.modifierFlags.intersection([.command, .control]).isEmpty
        else { return event }
        switch event.charactersIgnoringModifiers {
        case " ": model.press()
        case "r", "R": model.repeatLast()
        default: return event
        }
        return nil
      }
      Task { await model.open() }
      withExtendedLifetime((closing, keys)) { app.run() }
      exit(0)
    }

    @MainActor @Observable final class Model {
      enum State: Equatable { case opening, ready, recording, saving, done, failed(String) }

      private(set) var state = State.opening
      private(set) var index = 0
      private(set) var level = 0.0
      @ObservationIgnored private let folder: URL
      @ObservationIgnored private let microphone = MicrophoneSource()
      /// The microphone stays open while the window is, as with "Hey Kaido". Only the last second before Space is kept of what isn't recorded.
      @ObservationIgnored private var sound: [Float] = []
      @ObservationIgnored private var start: MonotonicTime?
      @ObservationIgnored private var pressed: MonotonicTime?

      init(folder: URL) { self.folder = folder }

      var line: Line { lines[min(index, lines.count - 1)] }

      func open() async {
        do {
          try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
          let audio = try await microphone.start()
          for await chunk in audio {
            if state == .opening { state = .ready }
            take(chunk)
          }
          state = .failed("The microphone stopped.")
        } catch { state = .failed("The microphone can’t be opened: \(error)") }
      }

      private func take(_ chunk: AudioChunk) {
        if start == nil { start = chunk.startedAt }
        sound += chunk.samples
        let power = chunk.samples.reduce(Float.zero) { $0 + $1 * $1 } / Float(chunk.samples.count)
        let now = Double(max(0, min(1, (10 * log10(max(power, 1e-9)) + 60) / 45)))
        level += (now - level) * (now > level ? 0.6 : 0.12)
        guard state != .recording, state != .saving, sound.count > 16_000 else { return }
        let extra = sound.count - 16_000
        sound.removeFirst(extra)
        start = start.map { $0 + .seconds(Double(extra) / 16_000) }
      }

      func press() {
        switch state {
        case .ready:
          pressed = .now()
          state = .recording
        case .recording:
          state = .saving
          Task {
            // The last word often ends after the finger has moved.
            try? await Task.sleep(for: .milliseconds(500))
            save()
          }
        default: break
        }
      }

      func repeatLast() {
        guard state == .ready || state == .done, index > 0 else { return }
        index -= 1
        state = .ready
      }

      private func save() {
        guard let start, let pressed else { return }
        let note = Note(line: line, pressed: (pressed - start).seconds)
        do {
          try Self.wave(sound).write(to: folder.appending(path: "\(line.id).wav"))
          try JSONEncoder().encode(note).write(to: folder.appending(path: "\(line.id).json"))
          print("saved \(line.id), \(sound.count / 16_000) s")
        } catch { return state = .failed("It couldn’t be saved: \(error)") }
        index += 1
        state = index < lines.count ? .ready : .done
        guard state == .done else { return }
        print("all of them")
        Task {
          try? await Task.sleep(for: .seconds(6))
          if state == .done { exit(0) }
        }
      }

      /// 16 kHz, one channel, 32-bit numbers.
      private static func wave(_ samples: [Float]) -> Data {
        var data = Data()
        func add<Number: FixedWidthInteger>(_ value: Number) {
          withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = UInt32(samples.count * 4)
        data += Data("RIFF".utf8)
        add(36 + bytes)
        data += Data("WAVEfmt ".utf8)
        add(UInt32(16))
        add(UInt16(3))
        add(UInt16(1))
        add(UInt32(16_000))
        add(UInt32(64_000))
        add(UInt16(4))
        add(UInt16(32))
        data += Data("data".utf8)
        add(bytes)
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
      }
    }

    private struct Page: View {
      let model: Model

      var body: some View {
        VStack(spacing: 22) {
          switch model.state {
          case .opening: ProgressView("Opening the microphone…")
          case .failed(let words): Text(words).foregroundStyle(.red)
          case .done:
            Image(systemName: "checkmark.circle.fill").font(.system(size: 54)).foregroundStyle(
              .green)
            Text("That’s all of them. Thank you!").font(.title)
            Text("The recordings stay on this Mac and get deleted after the test.")
              .foregroundStyle(.secondary)
          default: sentence
          }
        }
        .padding(36)
        .frame(width: 720, height: 460)
      }

      private var isOn: Bool { model.state != .ready }

      @ViewBuilder private var sentence: some View {
        Text("\(model.index + 1) of \(lines.count)").font(.callout).foregroundStyle(.secondary)
        Text(model.line.hint).font(.title3).foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
        Text(model.line.text)
          .font(.system(size: model.line.isDictation ? 19 : 30, weight: .semibold))
          .lineSpacing(model.line.isDictation ? 5 : 2)
          .multilineTextAlignment(model.line.isDictation ? .leading : .center)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        HStack(spacing: 12) {
          Circle().fill(isOn ? Color.red : Color.secondary.opacity(0.35)).frame(
            width: 14, height: 14)
          Capsule().fill(.quaternary).frame(width: 220, height: 8)
            .overlay(alignment: .leading) {
              Capsule().fill(isOn ? Color.red : Color.secondary)
                .frame(width: max(8, 220 * model.level), height: 8)
            }
        }
        Text(isOn ? "Press Space when you’re done" : "Press Space, then speak")
          .font(.title2.weight(.medium))
        Text(model.index > 0 && !isOn ? "R repeats the last one" : " ")
          .font(.callout).foregroundStyle(.secondary)
      }
    }
  }
#endif
