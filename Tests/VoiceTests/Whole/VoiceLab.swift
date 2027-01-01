import AVFoundation
import Accelerate
import FluidAudio
import Foundation
import Testing
import WingsuitCore

@testable import Voice

/// Not a test: writes down how pieces of many voices sound to the app, alone and with music, so that the limits in `VoiceJudge` can be measured
/// instead of guessed. `WINGSUIT_LAB=FOLDER`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["WINGSUIT_LAB"] != nil))
struct VoiceLab {
  /// Name, language and speed. Each is another person.
  static let voices: [(String, String)] = [
    ("Samantha", "en"), ("Daniel", "en"), ("Karen", "en"), ("Moira", "en"), ("Rishi", "en"),
    ("Tessa", "en"), ("Fred", "en"), ("Kathy", "en"), ("Ralph", "en"), ("Junior", "en"),
    ("Aman", "en"), ("Eddy (English (US))", "en"), ("Flo (English (US))", "en"),
    ("Reed (English (US))", "en"), ("Rocko (English (US))", "en"), ("Sandy (English (US))", "en"),
    ("Shelley (English (US))", "en"), ("Grandma (English (US))", "en"),
    ("Grandpa (English (US))", "en"),
    ("Anna", "de"), ("Eddy (German (Germany))", "de"), ("Flo (German (Germany))", "de"),
    ("Reed (German (Germany))", "de"), ("Rocko (German (Germany))", "de"),
    ("Sandy (German (Germany))", "de"), ("Shelley (German (Germany))", "de"),
    ("Grandma (German (Germany))", "de"), ("Grandpa (German (Germany))", "de"),
    ("Alice", "it"), ("Mónica", "es"), ("Paulina", "es"), ("Jacques", "fr"), ("Amélie", "fr"),
    ("Thomas", "fr"), ("Luciana", "pt"), ("Joana", "pt"), ("Ellen", "nl"), ("Xander", "nl"),
    ("Alva", "sv"), ("Sara", "da"), ("Nora", "nb"), ("Satu", "fi"), ("Zosia", "pl"),
  ]
  static let lines: [String: [String]] = [
    "en": [
      "And then she said we should all go to the lake on Sunday if the weather is nice",
      "Can you open the last message and tell me what it says about the meeting tomorrow",
      "I really don't know why this takes so long, but let's just wait another minute",
      "Please play the newest video of that channel and turn the volume down a little",
    ],
    "de": [
      "Warum kommst du denn erst jetzt? Wir haben gestern doch schon alles aufgeräumt",
      "Kannst du mir bitte sagen, wann wir morgen losfahren und wer noch alles mitkommt",
      "Ich weiß wirklich nicht, warum das so lange dauert, aber wir warten noch eine Minute",
      "Mach doch bitte das Fenster zu, es wird langsam ziemlich kalt hier drinnen",
    ],
    "it": [
      "Domenica andiamo tutti insieme al lago se il tempo è bello e fa caldo",
      "Puoi aprire l'ultimo messaggio e dirmi che cosa dice della riunione",
    ],
    "es": [
      "El domingo vamos todos juntos al lago si hace buen tiempo y no llueve",
      "Puedes abrir el último mensaje y decirme qué dice sobre la reunión",
    ],
    "fr": [
      "Dimanche nous allons tous ensemble au lac s'il fait beau et s'il ne pleut pas",
      "Peux-tu ouvrir le dernier message et me dire ce qu'il dit sur la réunion",
    ],
    "pt": [
      "No domingo vamos todos juntos ao lago se o tempo estiver bom e não chover",
      "Você pode abrir a última mensagem e me dizer o que ela diz sobre a reunião",
    ],
    "nl": ["Zondag gaan we met zijn allen naar het meer als het mooi weer is"],
    "sv": ["På söndag åker vi alla tillsammans till sjön om vädret är fint"],
    "da": ["På søndag tager vi alle sammen til søen hvis vejret er godt"],
    "nb": ["På søndag drar vi alle sammen til sjøen hvis været er fint"],
    "fi": ["Sunnuntaina menemme kaikki yhdessä järvelle jos sää on kaunis"],
    "pl": ["W niedzielę jedziemy wszyscy razem nad jezioro jeśli będzie ładna pogoda"],
  ]

  @Test func measure() async throws {
    let folder = URL(
      filePath: ProcessInfo.processInfo.environment["WINGSUIT_LAB"]!, directoryHint: .isDirectory)
    let own = OwnVoice()
    try await own.prepare()
    let music = Self.music()
    var out = ""
    let setting = ProcessInfo.processInfo.environment
    let part = Int(setting["WINGSUIT_LAB_PART"] ?? "") ?? 0
    let parts = Int(setting["WINGSUIT_LAB_PARTS"] ?? "") ?? 1
    for (place, (voice, language)) in Self.voices.enumerated() where place % parts == part {
      let short = voice.prefix { $0 != " " } + "-" + language
      for (number, line) in (Self.lines[language] ?? []).enumerated() {
        guard let sound = try? Self.spoken(line, voice, folder) else { continue }
        let voiced = VoiceTeacher.voiced(sound)
        guard voiced.count > 16_000 else { continue }
        for (condition, decibels) in [
          ("clean", nil), ("m10", 10), ("m3", 3),
        ] as [(String, Float?)] {
          let heard = decibels.map { Self.mixed(voiced, music, $0, seed: number) } ?? voiced
          for seconds in [0.8, 1.6, 3.0] {
            let count = Int(seconds * 16_000)
            guard heard.count >= count else { continue }
            // Two places in each sentence, the long ones once.
            for from in Set([0, heard.count - count]) {
              let print = try await own.print(of: Array(heard[from..<(from + count)]))
              out +=
                "\(short)\t\(language)\t\(number)\t\(condition)\t\(seconds)\t"
                + print.map { String(format: "%.5f", $0) }.joined(separator: " ") + "\n"
            }
          }
        }
      }
    }
    try out.write(
      to: folder.appending(path: "prints-\(part).tsv"), atomically: true, encoding: .utf8)
    print("LAB \(out.split(separator: "\n").count) pieces, music \(music.count)")
  }

  /// What others say in between, against the voice of a real person: the numbers in the file `WINGSUIT_LAB_PROFILE`, which never belongs in here.
  @Test func remarksAgainstAPerson() async throws {
    let setting = ProcessInfo.processInfo.environment
    guard let file = setting["WINGSUIT_LAB_PROFILE"], setting["WINGSUIT_LAB_PART"] ?? "0" == "0"
    else { return }
    let folder = URL(filePath: setting["WINGSUIT_LAB"]!, directoryHint: .isDirectory)
    let person = try JSONDecoder().decode([Float].self, from: Data(contentsOf: URL(filePath: file)))
    let own = OwnVoice()
    try await own.prepare()
    for voice in Self.voices.filter({ $0.1 == "en" }).map(\.0) {
      for remark in Spoken.remarks.map(\.1) {
        let sound = VoiceTeacher.voiced(try Self.spoken(remark, voice, folder))
        let seconds = Double(sound.count) / 16_000
        guard seconds >= 0.5 else { continue }
        let value = OwnVoice.likeness(try await own.print(of: sound), person)
        print(
          String(
            format: "LAB remark %.2f s, %.2f of %.2f, ", seconds, value,
            VoiceJudge.limit(for: seconds)) + voice + ": " + remark)
      }
    }
  }

  /// Names and words of another language in the middle of a sentence: what the recognizer makes of them with everything around them, and alone. One line
  /// of JSON for each in `heard-*.jsonl`, for `KIND=names scripts/errands.py`.
  @Test func otherLanguages() async throws {
    let setting = ProcessInfo.processInfo.environment
    let folder = URL(filePath: setting["WINGSUIT_LAB"]!, directoryHint: .isDirectory)
    let part = Int(setting["WINGSUIT_LAB_PART"] ?? "") ?? 0
    let parts = Int(setting["WINGSUIT_LAB_PARTS"] ?? "") ?? 1
    let models = try Recognizers(
      folder: FileManager.default.homeDirectoryForCurrentUser.appending(
        path: "Library/Application Support/Wingsuit/models/parakeet-v3"))
    var lines = ""
    let all = ["Eddy", "Reed", "Sandy"].flatMap { name in Self.foreign.map { (name, $0) } }
    for (index, (name, pieces)) in all.enumerated() where index % parts == part {
      var sound = [Float](repeating: 0, count: 3200)
      // The second one is what it's about.
      let said = pieces[1].1
      for (language, words) in pieces {
        let piece = try Self.spoken(words, "\(name) (\(Self.languages[language]!))", folder)
        sound += piece + [Float](repeating: 0, count: 1100)
      }
      sound += [Float](repeating: 0, count: 6400)
      let whole = try await models.decode(sound)
      let words = SecondHearing.words(of: whole.tokenTimings ?? [])
      let clock = ContinuousClock.now
      var parts: [[String: Any]] = []
      for part in SecondHearing.parts(of: words, length: Double(sound.count) / 16_000) {
        if let read = try await SecondHearing.read(part, of: words, in: sound, models) {
          parts.append(["heard": read.heard, "again": read.again])
        }
      }
      let line: [String: Any] = [
        "voice": name, "said": said, "whole": pieces.map(\.1).joined(separator: " "),
        "heard": whole.text, "parts": parts,
        "ms": (ContinuousClock.now - clock) / .milliseconds(1) / Double(max(1, parts.count)),
        "sure": words.map { "\($0.text) \(String(format: "%.2f", $0.least))" }
          .joined(separator: " "),
      ]
      let data = try JSONSerialization.data(withJSONObject: line, options: .sortedKeys)
      lines += String(decoding: data, as: UTF8.self) + "\n"
    }
    try lines.write(
      to: folder.appending(path: "heard-\(part).jsonl"), atomically: true, encoding: .utf8)
    print("LAB heard \(lines.split(separator: "\n").count)")
  }

  private static let languages = [
    "en": "English (US)", "pt": "Portuguese (Brazil)", "de": "German (Germany)",
    "es": "Spanish (Spain)", "fr": "French (France)", "it": "Italian (Italy)",
  ]
  private static let foreign: [[(String, String)]] = [
    [("en", "Please play the song"), ("pt", "Águas de Março"), ("en", "and turn it up")],
    [("en", "My favourite singer is"), ("pt", "Tom Jobim"), ("en", "and I love that song")],
    [("en", "I want to hear"), ("pt", "Garota de Ipanema")],
    [("en", "Can you put on"), ("pt", "Mas que nada"), ("en", "please")],
    [("en", "We ate at a place called"), ("es", "La casa de los abuelos"), ("en", "yesterday")],
    [("en", "She has that certain"), ("fr", "je ne sais quoi"), ("en", "you know")],
    [("de", "Ich höre beim Kochen gern"), ("pt", "Águas de Março"), ("de", "und tanze dazu")],
    [("en", "The German word is"), ("de", "Schmetterling"), ("en", "and it means butterfly")],
    [("en", "For dinner we're having"), ("pt", "pão de queijo"), ("en", "and salad")],
    [("en", "I've been listening to"), ("fr", "La vie en rose"), ("en", "all day")],
    [("en", "She said"), ("es", "muchas gracias"), ("en", "and left")],
    [("en", "He ordered a"), ("it", "panna cotta"), ("en", "for dessert")],
    [("en", "This feeling is called"), ("pt", "saudade"), ("en", "in Portuguese")],
    [("en", "Let's watch"), ("es", "La casa de papel"), ("en", "tonight")],
    [("en", "We stayed in"), ("pt", "Florianópolis"), ("en", "for two weeks")],
    [("en", "The song is called"), ("es", "Bésame mucho")],
    [("en", "My grandma makes the best"), ("de", "Kartoffelpuffer"), ("en", "in the world")],
    [("en", "I wrote"), ("fr", "joyeux anniversaire"), ("en", "on the card")],
    [("en", "We say"), ("pt", "tudo bem"), ("en", "all the time")],
    [("de", "Spiel bitte das Lied"), ("es", "Bésame mucho"), ("de", "und mach es lauter")],
  ]

  /// A loud song from a small loudspeaker, with and without somebody speaking over it: how often it would be turned down for nothing, and how soon for
  /// a voice.
  @Test func overLoudMusic() async throws {
    let setting = ProcessInfo.processInfo.environment
    let folder = URL(filePath: setting["WINGSUIT_LAB"]!, directoryHint: .isDirectory)
    let part = Int(setting["WINGSUIT_LAB_PART"] ?? "") ?? 0
    let parts = Int(setting["WINGSUIT_LAB_PARTS"] ?? "") ?? 1
    let music = Self.music()
    // Somebody sings, so to speak.
    let singer = try Self.spoken(Self.lines["en"]![0], "Karen", folder)
    var state: UInt64 = 99
    let room = (0..<2400).map { index -> Float in
      state = state &* 6_364_136_223_846_793_005 &+ 1
      let noise = Float(Int(state >> 48) - 32768) / 32768
      return (index == 40 ? 1 : 0) + noise * 0.25 * exp(-Float(index) / 420)
    }
    for (number, louder) in [Float(4), 8, 12, 16, 20, 26].enumerated() where number % parts == part
    {
      for drive in [Float(1), 3] {
        // 40 seconds: the song alone, and from second 20 on a sentence every five seconds.
        let length = 16_000 * 40
        var song = (0..<length).map { music[($0 + number * 90_000) % music.count] * 0.5 }
        for index in 0..<length {
          let place = index % (singer.count + 24_000)
          if place < singer.count { song[index] += singer[place] * 0.8 }
        }
        var heard = [Float](repeating: 0, count: length)
        let bent = song.map { drive > 1 ? tanh($0 * drive) / drive : $0 }
        vDSP_conv(
          [Float](repeating: 0, count: room.count) + bent, 1, room.reversed(), 1, &heard, 1,
          vDSP_Length(length), vDSP_Length(room.count))
        func power(_ x: ArraySlice<Float>) -> Float {
          x.reduce(0) { $0 + $1 * $1 } / Float(x.count)
        }
        let voice = try Self.spoken(Self.lines["en"]![1], "Daniel", folder)
        let factor = (power(voice[...]) * pow(10, louder / 10) / power(heard[...])).squareRoot()
        for index in heard.indices { heard[index] *= factor }
        var starts: [Int] = []
        for start in stride(from: 16_000 * 20, to: length - voice.count, by: 16_000 * 5) {
          starts.append(start)
          for (index, sample) in voice.enumerated() { heard[start + index] += sample }
        }
        var canceller = EchoCanceller()
        var (alarms, sure): ([Double], [Double]) = ([], [])
        var last = -10.0
        var line: [String] = []
        for at in stride(from: 0, to: length - 160, by: 160) {
          _ = canceller.process(
            microphone: Array(heard[at..<(at + 160)]), played: Array(song[at..<(at + 160)]))
          let time = Double(at) / 16_000
          line.append(String(format: "%.3f", canceller.evidence))
          if canceller.somebody > 0.62, time - last > 1.6 { sure.append(time); last = time }
        }
        try "\(starts.map { $0 / 160 }) \(voice.count / 160)\n\(line.joined(separator: " "))".write(
          to: folder.appending(path: "loud-\(Int(louder))-\(Int(drive)).txt"), atomically: true,
          encoding: .utf8)
        alarms = sure.filter { $0 < 20 && $0 > 2 }
        let delays = starts.map { start in
          sure.first { $0 >= Double(start) / 16_000 && $0 < Double(start + voice.count) / 16_000 }
            .map { $0 - Double(start) / 16_000 }
        }
        print(
          "LOUD song \(louder) dB louder, loudspeaker \(drive == 1 ? "clean" : "distorting"): for nothing \(alarms.count) times in 18 s, for the voice \(delays.map { $0.map { String(format: "%.2f", $0) } ?? "never" })"
        )
      }
    }
  }

  static func spoken(_ line: String, _ voice: String, _ folder: URL) throws -> [Float] {
    let name = "\(voice) \(line)".filter { $0.isLetter }.prefix(80)
    let file = folder.appending(path: "\(name).f32")
    if let data = try? Data(contentsOf: file) {
      return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }
    let samples = try GeneratedSpeech.samples(line, voice: voice, speed: 180)
    try samples.withUnsafeBytes { Data($0) }.write(to: file)
    return samples
  }

  /// A real piece of music that's on every Mac.
  static func music() -> [Float] {
    let folder =
      "/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources/Ringtones"
    var all: [Float] = []
    for name in (try? FileManager.default.contentsOfDirectory(atPath: folder))?.sorted() ?? []
    where all.count < 16_000 * 60 {
      guard let file = try? AVAudioFile(forReading: URL(filePath: folder + "/" + name)),
        let buffer = AVAudioPCMBuffer(
          pcmFormat: file.processingFormat, frameCapacity: UInt32(file.length)),
        (try? file.read(into: buffer)) != nil, let data = buffer.floatChannelData?[0]
      else { continue }
      let step = file.processingFormat.sampleRate / 16_000
      let count = Int(Double(buffer.frameLength) / step)
      all += (0..<count).map { data[Int(Double($0) * step)] }
    }
    return all
  }

  static func mixed(_ voice: [Float], _ music: [Float], _ decibels: Float, seed: Int) -> [Float] {
    guard !music.isEmpty else { return voice }
    let start = (seed * 7 + voice.count) % max(1, music.count - voice.count)
    let piece = Array(music[start..<min(music.count, start + voice.count)])
    func power(_ samples: [Float]) -> Float {
      samples.reduce(0) { $0 + $1 * $1 } / Float(max(1, samples.count))
    }
    let factor = (power(voice) / max(power(piece), 1e-9) / pow(10, decibels / 10)).squareRoot()
    return voice.enumerated().map { $1 + ($0 < piece.count ? piece[$0] * factor : 0) }
  }
}
