import Foundation
import Synchronization
import Testing
import WingsuitCore

@testable import Voice

/// Sentences as people say them, through the real recognizer and then through the real engine: does every word arrive, and does one
/// instruction stay one? `scripts/hear_test.sh` runs it and says what it means.
@Suite(.serialized, .enabled(if: Spoken.setting("TEST") == "1"))
struct VoiceTest {
  @Test func everyWordArrives() async throws {
    let engine = ParakeetEngine(sense: Spoken.sense)
    try #require(await engine.isInstalled, "the speech files are missing in WINGSUIT_HOME")
    try await engine.prepareInstalled()
    await Spoken.sense.prepare()
    engine.hearsOnlyNearVoice = !Spoken.off.contains("near")
    engine.tuning = Spoken.tuning
    if Spoken.setting("MUSIC") == "1" { engine.listenThroughMusic(when: { true }) }
    HearingTrace.shared.isOn = Spoken.setting("TRACE") == "1"
    // Without the file, or with it switched off, voices aren't compared.
    let own = OwnVoice()
    if !Spoken.off.contains("voices"), (try? await own.prepare()) != nil {
      engine.ownVoice = (own, nil)
    }
    var heard: [Heard] = []
    let all = try Spoken.all()
    for spoken in all {
      // As if they had read their sentences in Settings. Never from the recording that's being tested.
      if Spoken.setting("TAUGHT") == "1", spoken.isOwn {
        engine.ownVoice = (own, try await Spoken.taught(own, without: spoken.sources))
      } else if Spoken.setting("TAUGHT") == "1", let voice = spoken.voice {
        engine.ownVoice = (own, try await Spoken.taught(own, voice))
      } else if !Spoken.off.contains("voices"), await own.isInstalled {
        engine.ownVoice = (own, nil)
      }
      heard.append(try await listen(to: spoken, with: engine))
    }
    await engine.unload()
    Heard.report(heard)
    guard Spoken.setting("TASKS") != "0" else { return }
    // Nothing is computed here, so all of them can go at the same time, each at the speed it was spoken.
    let orders = await withTaskGroup(of: Ordered.self) { group in
      for one in heard where one.spoken.kind != .dictation && one.spoken.kind != .room {
        group.addTask { await Ordered.give(one) }
      }
      return await group.reduce(into: []) { $0.append($1) }
    }
    Ordered.report(orders)
  }

  /// As fast as the recognizer can. Everything it decides by the sound's own time, so nothing changes.
  private func listen(to spoken: Spoken, with engine: ParakeetEngine) async throws -> Heard {
    engine.setDictating(spoken.kind == .dictation)
    let start = MonotonicTime.now()
    let sound = spoken.samples
    let (stream, input) = AsyncStream<AudioChunk>.makeStream()
    for at in stride(from: 0, to: sound.count, by: 320) {
      input.yield(
        AudioChunk(
          samples: Array(sound[at..<min(at + 320, sound.count)]),
          startedAt: start + .seconds(Double(at) / 16_000)))
    }
    input.finish()
    var events: [(after: Double, event: SpeechEvent)] = []
    for try await event in engine.transcribe(stream) {
      let at =
        switch event {
        case .speechStarted(let time), .speechEnded(let time): time
        case .stopOverheard: MonotonicTime.now()
        case .transcript(let update): update.at
        }
      events.append(((at - start).seconds, event))
    }
    // It's reported together with the last words, not when the voice ended.
    for index in events.indices.dropLast() {
      if case .speechEnded = events[index].event { events[index].after = events[index + 1].after }
    }
    let took = MonotonicTime.now().milliseconds(since: start) / 1000
    if Spoken.setting("TRACE") == "1" {
      for sentence in HearingTrace.shared.sentences {
        print("TRACE \(spoken.name): \(sentence.line)")
        for reading in sentence.readings { print("TRACE     \(reading)") }
      }
      HearingTrace.shared.clear()
    }
    return Heard(spoken: spoken, start: start, events: events, took: took)
  }
}

/// One sentence and how it sounds.
struct Spoken: Sendable {
  enum Kind: String { case command, long, correction, dictation, room }
  var name: String
  var kind: Kind
  /// What was said, without the pauses.
  var text: String
  var samples: [Float]
  /// Where the last word ends, in seconds.
  var end: Double
  var isOwn = false
  /// The recordings it's made of.
  var sources: Set<String> = []
  /// Which computer voice it is.
  var voice: String?

  static func setting(_ name: String) -> String? {
    ProcessInfo.processInfo.environment["WINGSUIT_VOICE_" + name]
  }
  /// Parts of the listening that are switched off, to find the one that loses words.
  static let off = Set((setting("OFF") ?? "").split(separator: ",").map(String.init))

  /// The one that goes into the app, from the project.
  static let sense = TurnSense(
    URL(filePath: #filePath).deletingLastPathComponent().appending(
      path: "../../../Support/SmartTurn/smart_turn.mlmodelc"))

  static var tuning: HearingTuning {
    var tuning = HearingTuning()
    tuning.usesSoundTime = true
    tuning.usesMelody = !off.contains("melody")
    if let lead = setting("LEAD").flatMap(Int.init) { tuning.lead = lead * 16 }
    return tuning
  }

  /// The computer's voices from the list, and the recordings of a person if there are any.
  static func all() throws -> [Spoken] {
    let only = setting("ONLY").map { $0.split(separator: ",").map(String.init) }
    let (part, parts) = (
      setting("PART").flatMap(Int.init) ?? 0, max(1, setting("PARTS").flatMap(Int.init) ?? 1)
    )
    let file = URL(filePath: #filePath).deletingLastPathComponent()
      .appending(path: "../../Fixtures/VoiceTest.tsv")
    let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
      .filter { !$0.hasPrefix("#") }.map { $0.components(separatedBy: "\t") }
    let isWanted = { (name: String) in only?.contains { name.contains($0) } ?? true }
    var all: [() throws -> Spoken] = lines.filter { isWanted($0[0]) }.map { line in
      { try computer(line) }
    }
    if setting("OWN_ONLY") == "1" { all = [] }
    if let folder = setting("OWN").map({ URL(filePath: $0, directoryHint: .isDirectory) }) {
      all += try own(in: folder).filter { isWanted($0.name) }.map { one in { one } }
    }
    if setting("SHORT") == "1" {
      all = all.filter { (try? $0().kind) != .dictation }
    }
    return try all.enumerated().filter { $0.offset % parts == part }.map { try $0.element() }
  }

  // MARK: A computer's voice

  private static func computer(_ line: [String]) throws -> Spoken {
    let (name, voice, speed) = (line[0], line[1], Int(line[2]) ?? 175)
    let shapes = Set(line[3].split(separator: ",").map(String.init))
    var speech: [Float] = []
    for sentence in line[5].components(separatedBy: "|") {
      let text = sentence.trimmingCharacters(in: .whitespaces)
      let pause = text.prefixMatch(of: #/\[([0-9.]+)\]\s*/#)
      if let pause { speech += silence(Double(pause.1) ?? 0) }
      let words = pause.map { String(text[$0.range.upperBound...]) } ?? text
      // The voice speaks on after a pause like that, as somebody does who isn't done.
      let spoken = words.replacing(#/\[([0-9.]+)\]/#) {
        "[[slnc \(Int((Double($0.1) ?? 0) * 1000))]]"
      }
      speech += try Self.voice(spoken, voice: voice, speed: speed)
    }
    var text = line[5].replacing(#/\[[0-9.]+\]|\|/#, with: " ")
    let level: Float = shapes.contains("soft") ? -40 : shapes.contains("after-loud") ? -37 : -24
    speech = shaped(leveled(speech, to: level), shapes)
    var sound = shapes.contains("at-once") ? [] : silence(0.8)
    if shapes.contains("key") {
      // The click of the shortcut, and the first word comes 0.9 seconds after it.
      sound =
        silence(0.02)
        + (0..<640).map { index in
          0.06 * sin(Float(index * index) * 0.013) * exp(-Float(index) / 160)
        } + silence(0.86)
    }
    if line[4] == "room" { return try room(line, shapes, speech) }
    if shapes.contains("after-loud") {
      sound += leveled(try Self.voice("Open the calendar", voice: voice, speed: speed), to: -22)
      sound += silence(3)
      text = "Open the calendar " + text
    }
    sound += speech
    let end = Double(sound.count) / 16_000
    let kind = Kind(rawValue: line[4]) ?? .command
    // Whoever dictates presses the shortcut right behind the last word.
    sound += silence(kind == .dictation ? 0.15 : 3.4)
    let spoken = Spoken(
      name: name, kind: kind, text: text,
      samples: withNoise(sound, at: shapes.contains("noisy") ? -50 : -67), end: end, voice: voice)
    // Others who say something whenever there's a pause, so many decibels quieter.
    guard let others = shapes.first(where: { $0.hasPrefix("remarks-") }),
      let quieter = Float(others.dropFirst(8))
    else { return spoken }
    let (mixed, last) = try interrupted(spoken, quieter: quieter)
    return Spoken(name: name, kind: kind, text: text, samples: mixed, end: last, voice: voice)
  }

  /// Somebody else in the room, right after the user or all the time. Before that the user has said two other things, as they have in
  /// the app, unless it's `fresh`.
  private static func room(_ line: [String], _ shapes: Set<String>, _ speech: [Float]) throws
    -> Spoken
  {
    let (voice, speed) = (line[1], Int(line[2]) ?? 175)
    let isGerman = line[0].hasPrefix("de-")
    let before =
      shapes.contains("fresh")
      ? []
      : isGerman
        ? [
          "Öffne den Kalender und zeig mir die nächste Woche", "Geh ganz nach unten auf der Seite",
        ]
        : ["Open the calendar and show me next week", "Scroll down to the bottom of the page"]
    var sound = silence(0.8)
    for sentence in before {
      sound += leveled(try Self.voice(sentence, voice: voice, speed: speed), to: -24) + silence(2.5)
    }
    sound += leveled(speech, to: shapes.contains("softly") ? -36 : -24)
    let end = sound.count
    sound += silence(6)
    let talk = try stranger(voice == "Daniel" ? "Moira" : "Daniel")
    for shape in shapes { mix(talk, into: &sound, shape, after: end, near: -24) }
    return Spoken(
      name: line[0], kind: .room, text: (before + [line[5]]).joined(separator: " "),
      samples: withNoise(sound, at: -67), end: Double(end) / 16_000, voice: voice)
  }

  /// A computer voice, as if it had read the sentences in Settings.
  static func taught(_ own: OwnVoice, _ name: String) async throws -> [Float]? {
    let language = ["Anna", "Markus", "Petra"].contains(name) ? "de" : "en"
    let lines = VoiceLab.lines[language] ?? []
    var prints: [[Float]] = []
    for line in lines {
      prints.append(
        try await own.print(of: VoiceTeacher.voiced(try voice(line, voice: name, speed: 175))))
    }
    return prints.isEmpty ? nil : OwnVoice.mean(prints)
  }

  private static func stranger(_ voice: String) throws -> [Float] {
    leveled(
      try Self.voice(
        "And then she said we should all go to the lake on Sunday if the weather is nice, and his brother will come along with the dogs",
        voice: voice, speed: 185), to: 0)
  }

  /// `others-15`: right after the user, 15 decibels quieter. `tv-20`: all the time.
  private static func mix(
    _ talk: [Float], into sound: inout [Float], _ shape: String, after end: Int, near: Float
  ) {
    guard let distance = shape.split(separator: "-").last.flatMap({ Float($0) }) else { return }
    let level = pow(10, (near - distance) / 20)
    if shape.hasPrefix("tv") {
      for index in sound.indices { sound[index] += talk[index % talk.count] * level }
    } else if shape.hasPrefix("others") {
      for (index, sample) in talk.enumerated() where end + 4800 + index < sound.count {
        sound[end + 4800 + index] += sample * level
      }
    }
  }

  /// Made once and kept outside the project: the voices take longer than the recognizer.
  private static func voice(_ words: String, voice: String, speed: Int) throws -> [Float] {
    let folder = FileManager.default.homeDirectoryForCurrentUser
      .appending(path: "Library/Caches/dev.wingsuit.build/voice-test", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var hash: UInt64 = 5381
    for byte in "\(voice) \(speed) \(words)".utf8 { hash = hash &* 33 &+ UInt64(byte) }
    let file = folder.appending(path: "\(voice)-\(String(hash, radix: 36)).f32")
    if let data = try? Data(contentsOf: file) {
      return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }
    let samples = try GeneratedSpeech.samples(words, voice: voice, speed: speed)
    try samples.withUnsafeBytes { Data($0) }.write(to: file)
    return samples
  }

  private static func silence(_ seconds: Double) -> [Float] {
    [Float](repeating: 0, count: Int(seconds * 16_000))
  }

  /// As loud as somebody at the Mac: their loudest third of a second at so many decibels.
  private static func leveled(_ samples: [Float], to decibels: Float) -> [Float] {
    let levels = NearVoice.levels(of: samples).sorted(by: >)
    guard levels.count > 3 else { return samples }
    let now = levels[min(14, levels.count / 3)]
    let factor = pow(10, (decibels - now) / 20)
    return samples.map { $0 * factor }
  }

  private static func shaped(_ samples: [Float], _ shapes: Set<String>) -> [Float] {
    let count = Float(samples.count)
    return samples.enumerated().map { index, sample in
      let place = Float(index) / count
      var decibels: Float = 0
      if shapes.contains("quiet-start") { decibels = min(0, -18 + place / 0.6 * 18) }
      if shapes.contains("loud-start") { decibels = min(0, -(place - 0.3) / 0.7 * 16) }
      if shapes.contains("stressed-end"), Float(samples.count - index) > 8800 { decibels = -13 }
      if shapes.contains("rising"), Float(samples.count - index) < 8800 { decibels = 11 }
      return sample * pow(10, decibels / 20)
    }
  }

  /// The hum of a room.
  private static func withNoise(_ samples: [Float], at decibels: Float) -> [Float] {
    var seed: UInt64 = 1234
    var low: Float = 0
    let level = pow(10, decibels / 20) * 2.5
    return samples.map { sample in
      seed = seed &* 6_364_136_223_846_793_005 &+ 1
      let white = Float(Int(seed >> 48) - 32768) / 32768
      low += (white - low) * 0.35
      return sample + low * level
    }
  }

  // MARK: A person's voice

  private struct Note: Decodable {
    struct Line: Decodable { var id, language, text: String }
    var line: Line
    var pressed: Double
  }

  /// What was read into the recording window. From the key press on, as in the app.
  private static func own(in folder: URL) throws -> [Spoken] {
    let files = try FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: nil
    )
    .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    var all: [Spoken] = []
    for file in files {
      let note = try JSONDecoder().decode(Note.self, from: Data(contentsOf: file))
      let wave = try Data(contentsOf: file.deletingPathExtension().appendingPathExtension("wav"))
      let samples = wave.dropFirst(44).withUnsafeBytes { raw in
        Array(
          UnsafeRawBufferPointer(rebasing: raw[0..<(raw.count / 4 * 4)]).bindMemory(to: Float.self))
      }
      let said = Array(samples.dropFirst(Int(note.pressed * 16_000)))
      let kind: Kind =
        note.line.id == "dictation"
        ? .dictation
        : note.line.id == "correction"
          ? .correction : note.line.text.contains("…") ? .long : .command
      all.append(
        Spoken(
          name: "own-" + note.line.id, kind: kind,
          text: note.line.text.replacingOccurrences(of: "…", with: " "),
          samples: said + room(like: said, seconds: 3.4), end: lastSound(in: said), isOwn: true,
          sources: [note.line.id]))
    }
    // Several of them behind each other are a minute of dictation, with pauses to think.
    for (name, parts, pauses) in [
      ("own-dictation-a", ["three-steps", "anna", "loud-start", "correction"], [3.0, 2.0, 4.0]),
      ("own-dictation-b", ["anna", "quiet-start", "three-steps", "at-once"], [2.5, 5.0, 1.5]),
    ] {
      let some = parts.compactMap { part in all.first { $0.name == "own-" + part } }
      guard some.count == parts.count else { continue }
      var sound: [Float] = []
      for (index, one) in some.enumerated() {
        // Without the click of the key at the end.
        let part = Array(one.samples.prefix(Int((one.end + 0.12) * 16_000)))
        sound += part
        if index < pauses.count { sound += room(like: part, seconds: pauses[index]) }
      }
      all.append(
        Spoken(
          name: name, kind: .dictation, text: some.map(\.text).joined(separator: " "),
          samples: sound, end: Double(sound.count) / 16_000 - 0.12, isOwn: true, sources: Set(parts)
        ))
    }
    // Dictating while others in the room are about as loud: in the pauses, a third of a second behind the last word.
    if let long = all.first(where: { $0.name == "own-dictation" }) {
      for (name, quieter) in [
        ("own-dictation-room-louder", Float(-5)), ("own-dictation-room-loud", 3),
        ("own-dictation-room", 9),
      ] {
        let (sound, end) = try interrupted(long, quieter: quieter)
        all.append(
          Spoken(
            name: name, kind: .dictation, text: long.text, samples: sound, end: end, isOwn: true,
            sources: ["dictation"]))
      }
    }
    // And with somebody else in the room, whom only the microphone knows to be further away.
    let lines = ["at-once", "loud-start", "three-steps"].compactMap { part in
      all.first { $0.name == "own-" + part }
    }
    guard lines.count == 3 else { return all }
    for shape in ["others-15", "tv-20"] {
      var sound: [Float] = []
      for line in lines {
        sound += Array(line.samples.prefix(Int((line.end + 0.12) * 16_000)))
        if line.name != "own-three-steps" { sound += room(like: line.samples, seconds: 2.5) }
      }
      let end = sound.count - 1920
      sound += room(like: lines[0].samples, seconds: 6)
      mix(try stranger("Daniel"), into: &sound, shape, after: end, near: -24)
      all.append(
        Spoken(
          name: "own-room-" + shape, kind: .room, text: lines.map(\.text).joined(separator: " "),
          samples: sound, end: Double(end) / 16_000, isOwn: true,
          sources: ["at-once", "loud-start", "three-steps"]))
    }
    return all
  }

  /// What others say in a room where somebody dictates.
  static let remarks = [
    ("Moira", "Oh no"), ("Daniel", "Dinner is ready"), ("Karen", "Get out of the room please"),
    ("Rishi", "Why are you still here"), ("Tessa", "Okay we have to leave as well"),
    ("Moira", "Can somebody close the door"), ("Daniel", "No no no"),
  ]

  private static func interrupted(_ spoken: Spoken, quieter: Float) throws -> ([Float], Double) {
    let said = Array(spoken.samples.prefix(Int((spoken.end + 0.15) * 16_000)))
    let levels = NearVoice.levels(of: said)
    let near = NearVoice.reference(levels) ?? -24
    let least = NearVoice.hum(levels) + 14
    var (gaps, quiet) = ([Int](), 0)
    for (index, level) in levels.enumerated() {
      quiet = level < least ? quiet + 1 : 0
      if quiet == 18 { gaps.append(index - 2) }
    }
    let some = stride(from: 0, to: gaps.count, by: max(1, gaps.count / remarks.count)).map {
      gaps[$0]
    }
    var (sound, from) = ([Float](), 0)
    for (gap, remark) in zip(some, remarks.filter { $0.0 != spoken.voice }) {
      let place = gap * NearVoice.frame
      guard place > from else { continue }
      let words = leveled(
        try voice(remark.1, voice: remark.0, speed: 180), to: near - quieter)
      let hum = room(like: said, seconds: Double(words.count) / 16_000 + 0.45)
      sound +=
        said[from..<place] + zip(hum, words + [Float](repeating: 0, count: 7200)).map { $0 + $1 }
      from = place
    }
    sound += said[from...]
    return (sound, Double(sound.count) / 16_000 - 0.15)
  }

  /// Their voice, learned from all other recordings the way the app learns it from six sentences.
  static func taught(_ own: OwnVoice, without some: Set<String>) async throws -> [Float] {
    guard let folder = setting("OWN") else { return [] }
    var prints: [[Float]] = []
    for spoken in try Self.own(in: URL(filePath: folder, directoryHint: .isDirectory))
    where spoken.sources.count == 1 && !spoken.name.contains("room")
      && spoken.sources.isDisjoint(with: some)
    {
      let voiced = VoiceTeacher.voiced(
        Array(spoken.samples.prefix(Int((spoken.end + 0.1) * 16_000))))
      if voiced.count >= 16_000 {
        prints.append(try await own.print(of: Array(voiced.prefix(160_000))))
      }
    }
    return OwnVoice.mean(prints)
  }

  /// The quietest third of a second of a recording, over and over: how the room sounds when nobody speaks.
  private static func room(like sound: [Float], seconds: Double) -> [Float] {
    let length = 5120
    guard sound.count > length else { return silence(seconds) }
    var best = (power: Float.infinity, at: 0)
    for at in stride(from: 0, to: sound.count - length, by: 800) {
      let power = sound[at..<(at + length)].reduce(Float.zero) { $0 + $1 * $1 }
      if power < best.power { best = (power, at) }
    }
    let piece = sound[best.at..<(best.at + length)]
    let there = Array(piece) + piece.reversed()
    return (0..<Int(seconds * 16_000)).map { there[$0 % there.count] }
  }

  /// The end of the last word. The key that ends a recording comes half a second before its end and isn't one.
  private static func lastSound(in sound: [Float]) -> Double {
    let levels = NearVoice.levels(of: Array(sound.dropLast(9600)))
    let quiet = levels.sorted()[levels.count / 10]
    let voiced = levels.indices.filter { levels[$0] > quiet + 14 }
    // A click is over at once.
    let last = voiced.last { index in voiced.count { $0 > index - 12 && $0 <= index } >= 6 }
    return Double((last ?? levels.count) + 1) * 0.02
  }
}

/// What came out.
struct Heard: Sendable {
  var spoken: Spoken
  var start: MonotonicTime
  /// With the seconds since the first sample.
  var events: [(after: Double, event: SpeechEvent)]
  var took: Double

  var finals: [(after: Double, update: TranscriptUpdate)] {
    events.compactMap {
      if case .transcript(let update) = $0.event, update.isFinal, !update.text.isEmpty {
        ($0.after, update)
      } else {
        nil
      }
    }
  }
  var text: String { finals.map(\.update.text).joined(separator: " ") }

  static func report(_ all: [Heard]) {
    print("name\twords\tlost\tmisheard\tadded\tfirst word\tpieces\tover after\theard")
    for one in all {
      let result = Words.compare(one.spoken.text, one.text)
      print(
        [
          one.spoken.name, "\(result.count)", "\(result.lost)", "\(result.misheard)",
          "\(result.added)", result.keepsFirst ? "kept" : "LOST", "\(one.finals.count)",
          one.finals.last.map { String(format: "%.2f", $0.after - one.spoken.end) } ?? "-",
          one.finals.map(\.update.text).joined(separator: " / "),
        ].joined(separator: "\t"))
    }
    for (title, group) in [
      ("computer", all.filter { !$0.spoken.isOwn && $0.spoken.kind != .room }),
      ("person", all.filter { $0.spoken.isOwn && $0.spoken.kind != .room }),
      ("others in the room", all.filter { $0.spoken.kind == .room }),
    ] where !group.isEmpty {
      let results = group.map { Words.compare($0.spoken.text, $0.text) }
      let words = results.reduce(0) { $0 + $1.count }
      func share(_ count: Int) -> String {
        "\(count) of \(words) (\(String(format: "%.1f", 100 * Double(count) / Double(words))) %)"
      }
      print(
        "TOTAL \(title): \(group.count) sentences, first word kept \(results.count(where: \.keepsFirst)) of \(group.count), "
          + "lost \(share(results.reduce(0) { $0 + $1.lost })), misheard \(share(results.reduce(0) { $0 + $1.misheard })), "
          + "added \(results.reduce(0) { $0 + $1.added }), recognized in \(String(format: "%.0f", group.reduce(0) { $0 + $1.took })) s"
      )
    }
  }
}

/// Compares what was said with what was heard, word by word.
enum Words {
  struct Result {
    var count = 0
    /// Said, and nothing came out for it.
    var lost = 0
    /// Something else came out for it.
    var misheard = 0
    /// Came out, and nobody said it.
    var added = 0
    var keepsFirst = false
  }

  static func compare(_ said: String, _ heard: String) -> Result {
    let (a, b) = (split(said), split(heard))
    var cost = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
    for i in 0...a.count { cost[i][0] = i }
    for j in 0...b.count { cost[0][j] = j }
    for i in a.indices {
      for j in b.indices {
        cost[i + 1][j + 1] = min(
          cost[i][j] + (isSame(a[i], b[j]) ? 0 : 1), cost[i][j + 1] + 1, cost[i + 1][j] + 1)
      }
    }
    var result = Result(count: a.count)
    var (i, j) = (a.count, b.count)
    while i > 0 || j > 0 {
      if i > 0, j > 0, cost[i][j] == cost[i - 1][j - 1] + (isSame(a[i - 1], b[j - 1]) ? 0 : 1) {
        if !isSame(a[i - 1], b[j - 1]) { result.misheard += 1 }
        if i == 1 { result.keepsFirst = true }
        (i, j) = (i - 1, j - 1)
      } else if i > 0, cost[i][j] == cost[i - 1][j] + 1 {
        result.lost += 1
        i -= 1
      } else {
        result.added += 1
        j -= 1
      }
    }
    return result
  }

  private static let numbers = [
    "one": "1", "two": "2", "three": "3", "four": "4", "eight": "8", "ten": "10", "thirty": "30",
    "eleventh": "11th", "eins": "1", "zwei": "2", "drei": "3", "vier": "4", "acht": "8",
    "elften": "11",
  ]

  static func split(_ text: String) -> [String] {
    text.lowercased().replacingOccurrences(of: "’", with: "'")
      .replacingOccurrences(of: "%", with: " percent ").replacingOccurrences(
        of: "pdf", with: " pdf "
      )
      .split { !$0.isLetter && !$0.isNumber && $0 != "'" }.map { numbers[String($0)] ?? String($0) }
  }

  /// "Lina" is "Lena": it was heard, only spelled differently.
  static func isSame(_ a: String, _ b: String) -> Bool {
    a == b || a.count > 3 && b.count > 3 && Vocabulary.soundsLike(a, b)
  }
}
