import Foundation
import WingsuitCore

/// "Set a timer for 10 minutes", "remind me tomorrow at 9 to call mum", "erinnere mich in 20 Minuten an die Pizza": read without a model. The answer
/// always says when, so a mistake is seen at once. Whatever leaves a doubt is for the model.
struct PlanGrammar {
  let words: [Words.Word]
  let sentence: Words
  var now = Date()
  var calendar = Calendar.current

  private var texts: [String] { words.map(\.text) }

  func request() -> PlanRequest? {
    guard words.count <= 40, words.count >= 2 else { return nil }
    return cancel() ?? timer() ?? wakeup() ?? reminder() ?? agenda() ?? unplan() ?? shift()
      ?? event()
  }

  // MARK: The calendar

  /// Where in the sentence it's said when. Weeks count, too.
  private func when() -> (range: Range<Int>, isWeek: Bool)? {
    let moments = Moments(texts: texts, now: now, calendar: calendar)
    for index in texts.indices {
      if ["this", "next", "diese", "nachste", "die", "der"].contains(texts[index]),
        index + 1 < texts.count, ["week", "woche"].contains(texts[index + 1])
      {
        return (index..<(index + 2), true)
      }
      if let (moment, end) = moments.moment(at: index), moment.day != nil, moment.repeats == nil {
        let isLed = index > 0 && ["on", "am", "for", "fur"].contains(texts[index - 1])
        return ((isLed ? index - 1 : index)..<end, false)
      }
    }
    return nil
  }

  private static let questions: Set<String> = [
    "what's on", "what is on", "what's on my calendar", "what is on my calendar",
    "what's in my calendar", "what's on my schedule", "what's on the calendar", "what do i have",
    "what do i have on", "what do i have planned", "what do i have scheduled", "what have i got",
    "what have i got on", "do i have appointments", "do i have any appointments",
    "do i have an appointment", "do i have meetings", "do i have any meetings",
    "do i have anything",
    "do i have anything on", "do i have anything planned", "do i have plans", "do i have any plans",
    "am i free", "show me my calendar", "show my calendar", "what are my plans",
    "what are my appointments", "which appointments do i have", "what appointments do i have",
    "what meetings do i have", "what's my schedule", "what's planned", "what does my day look like",
    "what does my week look like", "how does my day look", "how does my week look",
    "was steht an", "was steht im kalender", "was steht in meinem kalender", "was liegt an",
    "was habe ich vor", "was hab ich vor", "welche termine habe ich", "welche termine hab ich",
    "was fur termine habe ich", "was fur termine hab ich", "habe ich termine", "hab ich termine",
    "habe ich einen termin", "hab ich einen termin", "habe ich was vor", "hab ich was vor",
    "habe ich etwas vor", "hab ich etwas vor", "bin ich frei", "bin ich noch frei",
    "wie sieht mein tag aus", "wie sieht mein kalender aus", "wie sieht meine woche aus",
    "zeig mir meine termine", "zeig mir meinen kalender", "was ist im kalender",
    "my appointments", "show my appointments", "show me my appointments", "appointments",
    "termine", "meine termine", "hab ich noch termine", "was steht noch an",
  ]

  private static let nextQuestions: Set<String> = [
    "when is my next appointment", "when's my next appointment", "what's my next appointment",
    "when is my next meeting", "when's my next meeting", "what's my next meeting",
    "when is my next event", "what's next on my calendar", "what's next in my calendar",
    "what is my next appointment", "what is my next meeting", "my next appointment",
    "wann ist mein nachster termin", "was ist mein nachster termin", "mein nachster termin",
    "wann habe ich den nachsten termin", "wann hab ich den nachsten termin",
    "wann habe ich meinen nachsten termin", "was steht als nachstes an",
    "was steht als nachstes im kalender",
  ]

  /// "What's on tomorrow?", "was steht am Montag an?"
  private func agenda() -> PlanRequest? {
    guard texts.count <= 13 else { return nil }
    if Self.nextQuestions.contains(texts.filter { $0 != "?" }.joined(separator: " ")) {
      var request = PlanRequest(.show, start: PlanTime(now), end: PlanTime(now + 60 * 86_400))
      request.isOnlyNext = true
      return request
    }
    let found = when()
    let rest = texts.indices.filter { index in
      found?.range.contains(index) != true
        && !["?", "please", "bitte", "so", "denn"].contains(texts[index])
    }.map { texts[$0] }.joined(separator: " ")
    // The "on" of "what's on tomorrow" belongs to the question, the one of "on Monday" to the day.
    guard Self.questions.contains(rest) || found != nil && Self.questions.contains(rest + " on"),
      found != nil || rest.contains("calendar") || rest.contains("kalender") || rest.contains("day")
        || rest.contains("tag") || rest.contains("week") || rest.contains("woche")
    else { return nil }
    let said =
      found.map { sentence.text(of: words[$0.range]) }
      ?? (rest.contains("week") || rest.contains("woche") ? "this week" : "today")
    let (start, end) = Moments.days(said, now: now, calendar: calendar)
    return PlanRequest(.show, start: start, end: end)
  }

  private static let calendars: [[String]] = [
    ["into", "my", "calendar"], ["to", "my", "calendar"], ["in", "my", "calendar"],
    ["on", "my", "calendar"], ["into", "the", "calendar"], ["to", "the", "calendar"],
    ["in", "the", "calendar"], ["from", "my", "calendar"], ["out", "of", "my", "calendar"],
    ["in", "meinen", "kalender", "ein"], ["in", "den", "kalender", "ein"],
    ["in", "meinen", "kalender"], ["in", "den", "kalender"], ["im", "kalender"],
    ["aus", "meinem", "kalender"], ["aus", "dem", "kalender"],
  ]

  private func calendarRange() -> Range<Int>? {
    for phrase in Self.calendars where phrase.count <= texts.count {
      for start in 0...(texts.count - phrase.count)
      where Array(texts[start..<(start + phrase.count)]) == phrase {
        return start..<(start + phrase.count)
      }
    }
    return nil
  }

  private static let articles: Set = [
    "a", "an", "the", "my", "ein", "eine", "einen", "der", "die", "das", "den", "dem", "mein",
    "meine", "meinen", "new", "neuen", "neues", ":", ",", "-", "please", "bitte", "mal", "dass",
    "that", "there's", "for", "fur", "event", "appointment", "termin", "called", "namens",
  ]
  private static let company: Set = ["with", "mit", "at", "bei", "beim"]

  /// What's left of the sentence, in the user's own words.
  private func title(without ranges: [Range<Int>], from start: Int) -> String? {
    var indices = Array(
      (start..<texts.count).filter { index in
        !ranges.contains { $0.contains(index) }
      })
    while let first = indices.first, Self.articles.contains(texts[first]),
      // "An appointment with the dentist" is called just that.
      !(["appointment", "termin"].contains(texts[first])
        && indices.dropFirst().first.map { Self.company.contains(texts[$0]) } == true)
    {
      indices.removeFirst()
    }
    while let last = indices.last,
      [",", ".", ":", "please", "bitte", "ein", "-", "for", "fur", "at"].contains(texts[last])
    {
      indices.removeLast()
    }
    guard !indices.isEmpty, indices.count <= 9 else { return nil }
    let said = indices.map { texts[$0] }
    guard
      !said.contains(where: {
        ["this", "that", "it", "dies", "diese", "hier", "every", "jeden"].contains($0)
      }),
      !isAboutTheScreen(indices[0]..<(indices[indices.count - 1] + 1))
    else { return nil }
    // Words that stood apart are put together: "lunch [tomorrow at 1] with Tom".
    var parts: [String] = []
    var run = [indices[0]]
    for index in indices.dropFirst() {
      if index == run[run.count - 1] + 1 {
        run.append(index)
      } else {
        parts.append(sentence.text(of: words[run[0]...run[run.count - 1]]))
        run = [index]
      }
    }
    parts.append(sentence.text(of: words[run[0]...run[run.count - 1]]))
    return parts.joined(separator: " ").replacing(" ,", with: ",")
  }

  /// "Move the meeting with Lena to 4 pm", "verschieb den Zahnarzt auf Freitag"
  private func shift() -> PlanRequest? {
    let verbs: Set = [
      "move", "reschedule", "postpone", "push", "shift", "verschieb", "verschiebe", "verleg",
      "verlege", "schieb", "schiebe",
    ]
    guard verbs.contains(texts[0]), texts.count <= 14,
      let to = texts.lastIndex(where: { ["to", "auf", "until"].contains($0) }), to > 1,
      to + 1 < texts.count,
      let start = Moments.target(
        sentence.text(of: words[(to + 1)...]), now: now, calendar: calendar),
      // "Move the file to Friday" isn't about a day with people.
      !Self.meetings.isDisjoint(with: texts[1..<to])
    else { return nil }
    var taken = [to..<texts.count]
    // "Appointment" alone would fit any of them, but beside a name it says nothing.
    for (index, word) in texts[1..<to].enumerated()
    where ["appointment", "termin", "event"].contains(word) && to > 3 {
      taken.append((index + 1)..<(index + 2))
    }
    guard var title = title(without: taken, from: 1) else { return nil }
    for link in ["with ", "mit ", "at ", "beim ", "bei "]
    where title.lowercased().hasPrefix(link) { title = String(title.dropFirst(link.count)) }
    return PlanRequest(.change, title: title, start: start)
  }

  /// What people have in their calendars.
  private static let meetings: Set = [
    "call", "meeting", "appointment", "lunch", "dinner", "breakfast", "coffee", "interview",
    "visit", "workout", "haircut", "dentist", "doctor", "checkup", "drinks", "date", "event",
    "yoga", "termin", "treffen", "essen", "anruf", "telefonat", "zahnarzt", "arzt", "friseur",
    "besprechung", "kaffee", "mittagessen", "abendessen", "fruhstuck",
  ]

  /// "Put lunch with Tom on Friday at 1 in my calendar", "trag morgen um 9 Zahnarzt in den Kalender ein", "schedule a call with Lena tomorrow at 3"
  private func event() -> PlanRequest? {
    let verbs: Set = [
      "put", "add", "enter", "schedule", "plan", "create", "make", "note", "write", "trag", "trage",
      "setz", "setze", "schreib", "schreibe", "pack", "notier", "notiere", "erstell", "erstelle",
    ]
    let place = calendarRange()
    // "Schedule this post for tomorrow at 9" is about something else than a day with people.
    guard verbs.contains(texts[0]),
      place != nil || texts[0] == "schedule" && !Self.meetings.isDisjoint(with: texts),
      let (range, isWeek) = when(), !isWeek
    else { return nil }
    let moments = Moments(texts: texts, now: now, calendar: calendar)
    let first =
      ["on", "am", "for", "fur"].contains(texts[range.lowerBound])
      ? range.lowerBound + 1 : range.lowerBound
    guard let (moment, _) = moments.moment(at: first) ?? moments.moment(at: range.lowerBound),
      let start = moments.resolve(moment),
      // "The meeting on Monday" is one they're looking at. What it's about and when it is stands there.
      start.hasTime || !["the", "den", "die", "das"].contains(texts[1])
    else { return nil }
    var taken = [range] + (place.map { [$0] } ?? [])
    // "… for two hours"
    var minutes: Double?
    if let link = texts.indices.first(where: { index in
      ["for", "fur"].contains(texts[index]) && moments.duration(at: index + 1) != nil
    }), let (seconds, end) = moments.duration(at: link + 1), seconds < 86_400 {
      minutes = seconds / 60
      taken.append(link..<end)
    }
    guard let title = title(without: taken, from: 1) else { return nil }
    return PlanRequest(.addEvent, title: Self.big(title), start: start, minutes: minutes)
  }

  /// "Cancel my dentist appointment", "streich den Termin mit Tom"
  private func unplan() -> PlanRequest? {
    let verbs: Set = [
      "cancel", "delete", "remove", "streich", "streiche", "losch", "losche", "entfern", "entferne",
    ]
    let nouns: Set = ["appointment", "event", "termin", "reminder", "erinnerung"]
    let place = calendarRange()
    guard verbs.contains(texts[0]), words.count <= 14,
      place != nil || texts.contains(where: nouns.contains) || texts.contains("meeting")
    else { return nil }
    // "The reminder banner" is no reminder.
    let after: Set = [
      "with", "at", "for", "about", "to", "on", "in", "from", "of", "tomorrow", "today", "next",
      "mit", "bei", "beim", "am", "um", "zum", "zur", "fur", "an", "von", "vom", "im", "aus",
      "morgen",
      "heute", "nachsten", "please", "bitte", ",",
    ]
    if place == nil, let noun = texts.firstIndex(where: nouns.contains), noun + 1 < texts.count,
      !after.contains(texts[noun + 1])
    {
      return nil
    }
    let taken =
      texts.indices.filter { nouns.contains(texts[$0]) }.map { $0..<($0 + 1) }
      + (place.map { [$0] } ?? []) + (when().map { [$0.range] } ?? [])
    guard var title = title(without: taken, from: 1) else { return nil }
    for link in [
      "with ", "at ", "mit ", "beim ", "bei ", "zum ", "zur ", "for ", "to ", "an ", "the ",
    ]
    where title.lowercased().hasPrefix(link) {
      title = String(title.dropFirst(link.count))
    }
    guard !title.isEmpty, title.lowercased() != "meeting" else { return nil }
    // "… tomorrow at 3": there may be another one with this name.
    let start = when().flatMap { found -> PlanTime? in
      guard !found.isWeek else { return nil }
      return Moments.read(sentence.text(of: words[found.range]), now: now, calendar: calendar)?.time
    }
    return PlanRequest(.remove, title: title, start: start)
  }

  // MARK: Timers

  private static let timers: Set = ["timer", "countdown", "kurzzeitwecker", "alarm", "wecker"]
  private static let small: Set = [
    "set", "start", "make", "create", "run", "give", "put", "begin", "stell", "stelle", "starte",
    "mach", "mache", "setz", "setze", "me", "mir", "us", "uns", "up", "on", "a", "an", "the",
    "einen", "ein", "den", "my", "meinen", "please", "bitte", "mal", "for", "auf", "fur", "von",
    "of", "to", "new", "neuen", "another", "noch", "called", "named", "namens", "-", ",", "with",
    "mit", "stellen", "starten", "machen", "that", "lasts", "that's", "long", "now", "jetzt", "ab",
  ]

  /// "Nudeltimer" is a timer for "Nudel".
  private func timerWord() -> (index: Int, name: String?)? {
    if let index = texts.firstIndex(where: Self.timers.contains) { return (index, nil) }
    guard let index = texts.firstIndex(where: { $0.count > 6 && $0.hasSuffix("timer") }) else {
      return nil
    }
    let whole = sentence.text(of: words[index...index])
    return (
      index, String(whole.dropLast(5)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    )
  }

  private func timer() -> PlanRequest? {
    guard let (place, compound) = timerWord() else { return nil }
    let moments = Moments(texts: texts, now: now, calendar: calendar)
    guard
      let start = texts.indices.first(where: { index in
        // "Set a 10 minute timer": the article isn't "one".
        guard let found = moments.duration(at: index) else { return false }
        return found.end - index > 1 || found.seconds > 0
      }), let (seconds, end) = moments.duration(at: start), seconds >= 1, seconds <= 86_400
    else { return nil }
    let rest = texts.indices.filter {
      !(start..<end).contains($0) && $0 != place && !Self.small.contains(texts[$0])
    }
    guard let name = name(rest, or: compound) else { return nil }
    return PlanRequest(
      .timer, title: name.isEmpty ? nil : Self.big(name), minutes: seconds / 60)
  }

  /// What's left over is what it's for, as long as it stands together and asks for nothing.
  private func name(_ rest: [Int], or compound: String?) -> String? {
    guard let first = rest.first, let last = rest.last else { return compound ?? "" }
    // A sleep timer stops something. This one only rings.
    guard compound == nil, last - first == rest.count - 1, rest.count <= 5,
      !["sleep", "schlaf"].contains(texts[first]),
      rest.allSatisfy({
        !MoveGrammar.orders.contains(texts[$0]) && !["and", "und"].contains(texts[$0])
      })
    else { return nil }
    return Self.plain(sentence.text(of: words[first...last]))
  }

  /// "Set an alarm for 7", "weck mich morgen um halb acht": a timer that ends at a time.
  private func wakeup() -> PlanRequest? {
    let openings: [[String]] = [
      ["wake", "me", "up"], ["wake", "me"], ["weck", "mich"], ["wecke", "mich"],
    ]
    let nouns: Set = ["alarm", "wecker"]
    let verbs: Set = ["set", "make", "create", "add", "stell", "stelle", "mach"]
    let small: Set = [
      "a", "an", "the", "my", "for", "at", "me", "auf", "um", "mir", "einen", "den", "meinen",
      "please", "bitte", "mal", "up",
    ]
    var rest: [Int]
    if let opening = openings.first(where: { texts.starts(with: $0) }) {
      rest = Array(texts.indices.dropFirst(opening.count))
    } else if verbs.contains(texts[0]), let noun = texts.firstIndex(where: nouns.contains) {
      rest = texts.indices.filter { $0 != 0 && $0 != noun }
    } else {
      return nil
    }
    while let last = rest.last, ["please", "bitte", ".", "!"].contains(texts[last]) {
      rest.removeLast()
    }
    while let first = rest.first, small.contains(texts[first]) { rest.removeFirst() }
    guard let first = rest.first, let last = rest.last, last - first == rest.count - 1 else {
      return nil
    }
    let said = sentence.text(of: words[first...last])
    let found =
      ["", "at ", "um ", "in "].lazy.compactMap { link in
        Moments.read(link + said, now: now, calendar: calendar)
      }.first { $0.time.hasTime && $0.repeats == nil }
    guard var time = found?.time else { return nil }
    let isGerman = texts.contains("wecker") || texts[0].hasPrefix("weck")
    // Whoever wants to be woken at 7 doesn't mean the evening.
    let hour = calendar.component(.hour, from: time.date)
    let evening: Set = ["pm", "p.m.", "evening", "tonight", "abend", "abends", "in"]
    let isPlain = evening.isDisjoint(with: texts) && !said.contains("\(hour)")
    if isGerman || texts[0] == "wake", (16...23).contains(hour), isPlain {
      time.date = calendar.date(byAdding: .hour, value: -12, to: time.date) ?? time.date
      if time.date <= now {
        time.date = calendar.date(byAdding: .day, value: 1, to: time.date) ?? time.date
      }
    }
    return PlanRequest(.timer, title: isGerman ? "Wecker" : "Alarm", start: time)
  }

  private func cancel() -> PlanRequest? {
    guard let (place, compound) = timerWord(), words.count <= 8 else { return nil }
    let ends: Set = [
      "cancel", "stop", "delete", "remove", "end", "kill", "stopp", "stoppe", "beende", "losch",
      "losche", "off", "aus", "abbrechen", "stoppen", "loschen", "weg", "ausmachen", "beenden",
    ]
    guard !ends.isDisjoint(with: texts) else { return nil }
    let more: Set = ["turn", "switch", "schalt", "schalte", "mach", "mache", "brich", "ab"]
    let rest = texts.indices.filter {
      $0 != place && !ends.contains(texts[$0]) && !more.contains(texts[$0])
        && !Self.small.contains(texts[$0])
    }
    guard let name = name(rest, or: compound) else { return nil }
    // "My work alarm" is one in the user's clock.
    if ["alarm", "wecker"].contains(texts[place]), !name.isEmpty { return nil }
    return PlanRequest(.remove, title: name.isEmpty ? "Timer" : name + " timer")
  }

  // MARK: Reminders

  private static let openings: [[String]] = [
    ["remind", "me"], ["set", "a", "reminder"], ["set", "me", "a", "reminder"],
    ["make", "a", "reminder"], ["create", "a", "reminder"], ["add", "a", "reminder"],
    ["erinner", "mich"], ["erinnere", "mich"], ["erinner", "mich", "mal"],
    ["mach", "mir", "eine", "erinnerung"], ["erstell", "eine", "erinnerung"],
    ["stell", "mir", "eine", "erinnerung"],
  ]
  /// Between the opening and what it's about.
  private static let links: Set = [
    "to", "about", "of", "that", "for", "daran", "dran", "an", "am", "ans", "dass", ",", "bitte",
    "please", "fur", "und", "and", ":", "-", "mal", "bitte",
  ]

  private func reminder() -> PlanRequest? {
    guard
      let opening = Self.openings.filter({ texts.starts(with: $0) }).max(by: { $0.count < $1.count }
      )
    else { return nil }
    let moments = Moments(texts: texts, now: now, calendar: calendar)
    var (from, to) = (opening.count, texts.count)
    while to > from, ["please", "bitte", ".", "!", ","].contains(texts[to - 1]) { to -= 1 }
    func skipLinks() {
      while from < to, Self.links.contains(texts[from]), moments.moment(at: from) == nil {
        from += 1
      }
    }
    // "Remind me what I did yesterday" is a question.
    let questions: Set = [
      "what", "who", "how", "where", "why", "which", "was", "wer", "wie", "wo", "warum", "welche",
      "welcher", "welches", "if", "ob",
    ]
    if from < to, questions.contains(texts[from]) { return nil }
    let isOfSomething = texts.indices.contains(from) && texts[from] == "of"
    skipLinks()
    var found: Moments.Moment?
    if let (first, end) = moments.moment(at: from), end <= to {
      (found, from) = (first, end)
      skipLinks()
    }
    // "… to call mum tomorrow at 9": it may as well be at the end.
    if found?.isComplete != true,
      let (last, start) = (from..<to).lazy.compactMap({ index -> (Moments.Moment, Int)? in
        guard index > from || found == nil, let (moment, end) = moments.moment(at: index), end == to
        else { return nil }
        return (moment, index)
      }).first
    {
      if let first = found {
        // "Tomorrow … at 9". Twice the same would be a contradiction.
        guard (first.hour == nil) != (last.hour == nil) else { return nil }
        found = first.hour == nil ? Moments.joined(first, last) : Moments.joined(last, first)
      } else {
        found = last
      }
      to = start
      while to > from, [",", "for", "fur"].contains(texts[to - 1]) { to -= 1 }
    }
    guard from < to, !isAboutTheScreen(from..<to) else { return nil }
    let title = Self.plain(sentence.text(of: words[from..<to]))
    // "Remind me of her name" isn't about later either.
    guard !title.isEmpty, found != nil || !isOfSomething else { return nil }
    var time: PlanTime?
    if let found {
      guard let when = moments.resolve(found) else { return nil }
      time = when
    }
    return PlanRequest(.addReminder, title: Self.big(title), start: time, repeats: found?.repeats)
  }

  /// "Remind me about this", "… when I'm home", "… and open the page": somebody has to look or to think.
  private func isAboutTheScreen(_ range: Range<Int>) -> Bool {
    let said = Array(texts[range])
    let hints: Set = [
      "this", "that", "these", "those", "it", "them", "here", "das", "dies", "diese", "dieses",
      "diesen", "hier", "darauf", "davon", "when", "wenn", "sobald", "until", "bis", "every",
      "jeden",
      "jede",
    ]
    // "Das Training" is about something, "daran, das" isn't yet.
    let core = said.count > 1 && said[0] == "das" ? Array(said.dropFirst()) : said
    if core.count <= 3, !hints.isDisjoint(with: core) { return true }
    if !Set(["when", "wenn", "sobald", "every", "jeden", "jede", "until"]).isDisjoint(with: said) {
      return true
    }
    return said.indices.dropFirst().contains { index in
      ["and", "then", "und", "dann"].contains(said[index - 1])
        && ["open", "play", "show", "search", "send", "offne", "spiel", "zeig", "such", "schick"]
          .contains(said[index])
    }
  }

  /// "Mama anzurufen" → "Mama anrufen", "Milch zu kaufen" → "Milch kaufen", "I have to pay the rent" → "Pay the rent"
  static func plain(_ title: String) -> String {
    var text = title
    for start in ["I have to ", "I need to ", "I should ", "I must ", "i have to ", "i need to "]
    where text.hasPrefix(start) {
      text = String(text.dropFirst(start.count))
    }
    text = text.replacing(
      /\b(an|auf|ab|aus|ein|mit|zurück|vor|weg|los|nach|her|hin|um|fest|fertig|vorbei|raus|rein|runter|hoch|zu)zu([a-zäöüß]+n)$/
    ) { "\($0.1)\($0.2)" }
    text = text.replacing(#/ zu ([a-zäöüß]+n)$/#) { " \($0.1)" }
    // "An den Müll": on a list it's only "Müll".
    text = text.replacing(#/^(die|der|das|den|dem) /#, with: "")
    return text.trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;-"))
  }

  static func big(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}
