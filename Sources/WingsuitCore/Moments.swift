import Foundation

/// "Tomorrow at 9", "in half an hour", "am Freitag um halb 6", "every day at 8": when somebody means, read out of comparable words.
public struct Moments {
  /// What has been said about it. Day and time may stand in different places of a sentence.
  public struct Moment: Equatable {
    /// From now on, in seconds.
    public var offset: Double?
    /// The beginning of that day.
    public var day: Date?
    public var hour: Int?
    public var minute = 0
    /// "9 pm", "21:00", "abends": there's no second way to read it.
    var isCertain = false
    /// 12 for the afternoon and the evening.
    var half: Int?
    public var repeats: PlanRequest.Repeat?

    public var isComplete: Bool { offset != nil || day != nil && hour != nil }
  }

  let texts: [String]
  let now: Date
  let calendar: Calendar

  /// `texts`: lower case, without accents, and every sign a word of its own.
  public init(texts: [String], now: Date = Date(), calendar: Calendar = .current) {
    (self.texts, self.now, self.calendar) = (texts, now, calendar)
  }

  /// "Tomorrow at 8", "Freitag um 13 Uhr", the way somebody or a small model has written it down. Nil when it isn't only a time.
  public static func read(
    _ text: String, now: Date = Date(), calendar: Calendar = .current
  ) -> (time: PlanTime, repeats: PlanRequest.Repeat?)? {
    let words = split(text)
    func read(_ words: [String]) -> (PlanTime, PlanRequest.Repeat?)? {
      let moments = Moments(texts: words, now: now, calendar: calendar)
      guard let (moment, end) = moments.moment(at: 0),
        words[end...].allSatisfy({ [".", ",", "!"].contains($0) }),
        let time = moments.resolve(moment)
      else { return nil }
      return (time, moment.repeats)
    }
    if let found = read(words) { return found }
    // "Friday 1", "morgen 8"
    guard let number = words.lastIndex(where: { Int($0) != nil }), number > 0 else { return nil }
    return read(Array(words[..<number]) + ["at"] + words[number...])
  }

  /// Where something is moved to: "4 pm" keeps its day, "Friday" keeps its hour, and "Friday at 4" says both.
  public static func target(
    _ text: String, now: Date = Date(), calendar: Calendar = .current
  ) -> PlanTime? {
    var words = split(text)
    while let first = words.first, ["to", "auf", "on", "am"].contains(first) { words.removeFirst() }
    let said = words.joined(separator: " ")
    let found = ["", "at "].lazy.compactMap { link in
      read(link + said, now: now, calendar: calendar).map { (link, $0) }
    }.first
    guard let (link, (time, repeats)) = found, repeats == nil else { return nil }
    let moments = Moments(texts: split(link + said), now: now, calendar: calendar)
    var target = time
    if let moment = moments.moment(at: 0)?.moment, moment.day == nil, moment.offset == nil {
      target.isOnlyTime = true
      // "To 9" is the morning and "to 4" the afternoon, whatever time it is now.
      if var hour = moment.hour, !moment.isCertain, moment.half == nil, (1...12).contains(hour) {
        if hour <= 6 { hour += 12 }
        target.date =
          calendar.date(bySettingHour: hour, minute: moment.minute, second: 0, of: now)
          ?? time.date
      }
    }
    return target
  }

  /// "Tomorrow", "Monday", "this week", "nächste Woche": from which day to which. Today, when it can't be read.
  public static func days(
    _ text: String, now: Date = Date(), calendar: Calendar = .current
  ) -> (start: PlanTime, end: PlanTime) {
    let today = calendar.startOfDay(for: now)
    let words = split(text)
    if words.contains("week") || words.contains("woche") {
      let isNext = !Set(["next", "nachste", "nachsten", "kommende", "kommenden"]).isDisjoint(
        with: words)
      let monday =
        calendar.nextDate(
          after: today, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime) ?? today
      let start = isNext ? monday : today
      let after = isNext ? calendar.date(byAdding: .day, value: 7, to: monday) ?? monday : monday
      // Up to its Sunday.
      let end = calendar.date(byAdding: .day, value: -1, to: after) ?? after
      return (PlanTime(start, hasTime: false), PlanTime(end, hasTime: false))
    }
    // "What's planned for tomorrow"
    let links: Set = ["for", "fur", "on", "am", "at"]
    let bare =
      words.first.map(links.contains) == true ? words.dropFirst().joined(separator: " ") : text
    let time =
      read(text, now: now, calendar: calendar) ?? read(bare, now: now, calendar: calendar)
    let day = calendar.startOfDay(for: time?.time.date ?? now)
    return (PlanTime(day, hasTime: false), PlanTime(day, hasTime: false))
  }

  static func split(_ text: String) -> [String] {
    var words: [String] = []
    var word = ""
    let plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
      .replacing("ß", with: "ss")
    let letters = Array(plain)
    for (index, letter) in letters.enumerated() {
      let next = index + 1 < letters.count ? letters[index + 1] : " "
      let joins = !word.isEmpty && "'’.".contains(letter) && (next.isLetter || next.isNumber)
      if letter.isLetter || letter.isNumber || joins {
        word.append(letter)
      } else {
        if !word.isEmpty { words.append(word) }
        word = ""
        if !letter.isWhitespace { words.append(String(letter)) }
      }
    }
    return word.isEmpty ? words : words + [word]
  }

  // MARK: Numbers

  public static let numbers: [String: Double] = [
    "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
    "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20,
    "thirty": 30, "forty": 40, "forty-five": 45, "fifty": 50, "sixty": 60, "ninety": 90,
    "ein": 1, "eine": 1, "einer": 1, "einem": 1, "eins": 1, "zwei": 2, "drei": 3, "vier": 4,
    "funf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9, "zehn": 10, "elf": 11, "zwolf": 12,
    "funfzehn": 15, "zwanzig": 20, "dreissig": 30, "vierzig": 40, "funfzig": 50, "sechzig": 60,
    "neunzig": 90, "anderthalb": 1.5, "eineinhalb": 1.5, "zweieinhalb": 2.5, "dreieinhalb": 3.5,
  ]

  private func text(_ index: Int) -> String? { texts.indices.contains(index) ? texts[index] : nil }

  private func number(_ index: Int) -> Double? {
    guard let text = text(index) else { return nil }
    return Self.numbers[text] ?? Double(text)
  }

  private static func unit(_ word: String?) -> Double? {
    switch word {
    case "second", "seconds", "sec", "secs", "sekunde", "sekunden", "sek": 1
    case "minute", "minutes", "min", "mins", "minuten": 60
    case "hour", "hours", "hr", "hrs", "h", "stunde", "stunden", "std": 3600
    case "day", "days", "tag", "tage", "tagen": 86_400
    case "week", "weeks", "woche", "wochen": 604_800
    default: nil
    }
  }

  /// "10 minutes", "an hour and a half", "1 hour 30 minutes", "eine halbe Stunde", "10-minute". Returns the seconds and where it ends.
  public func duration(at start: Int) -> (seconds: Double, end: Int)? {
    var index = start
    var all = 0.0
    while true {
      var at = index
      if all > 0, ["and", "und", ","].contains(text(at)) { at += 1 }
      // "and a half", after a whole hour
      if all > 0, text(at) == "a", text(at + 1) == "half" || text(at + 1) == "quarter" {
        let last = Self.unit(text(index - 1)) ?? 3600
        all += last * (text(at + 1) == "half" ? 0.5 : 0.25)
        index = at + 2
        continue
      }
      var amount: Double?
      if text(at) == "half" {
        // "half an hour", "half a minute"
        amount = 0.5
        at += ["a", "an"].contains(text(at + 1)) ? 2 : 1
      } else if let number = number(at) {
        amount = number
        at += 1
        if ["halbe", "halben"].contains(text(at)) {
          amount = 0.5
          at += 1
        } else if text(at) == "half" {
          amount = 0.5
          at += 1
        } else if text(at) == "and", text(at + 1) == "a", text(at + 2) == "half" {
          amount = number + 0.5
          at += 3
        } else if text(at) == "," || text(at) == ".", let part = text(at + 1),
          let digits = Double("0." + part), part.allSatisfy(\.isNumber),
          Self.unit(text(at + 2)) != nil
        {
          amount = number + digits
          at += 2
        }
        if text(at) == "-" { at += 1 }
      }
      guard let amount, let unit = Self.unit(text(at)) else { break }
      all += amount * unit
      index = at + 1
    }
    return all > 0 ? (all, index) : nil
  }

  // MARK: Days

  static let weekdays: [String: Int] = [
    "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6,
    "saturday": 7, "sonntag": 1, "montag": 2, "dienstag": 3, "mittwoch": 4, "donnerstag": 5,
    "freitag": 6, "samstag": 7, "sonnabend": 7,
  ]
  private static let months: [String: Int] = [
    "january": 1, "february": 2, "march": 3, "april": 4, "may": 5, "june": 6, "july": 7,
    "august": 8, "september": 9, "october": 10, "november": 11, "december": 12, "januar": 1,
    "februar": 2, "marz": 3, "mai": 5, "juni": 6, "juli": 7, "oktober": 10, "dezember": 12,
  ]
  /// Which hour somebody means who says no hour, and whether it's in the second half of the day.
  private static let parts: [String: (hour: Int, half: Int)] = [
    "morning": (9, 0), "noon": (12, 12), "afternoon": (15, 12), "evening": (19, 12),
    "night": (21, 12), "fruh": (8, 0), "vormittag": (10, 0), "mittag": (12, 12),
    "nachmittag": (15, 12), "abend": (19, 12), "nacht": (22, 12),
  ]

  private func day(_ ahead: Int) -> Date? {
    calendar.date(byAdding: .day, value: ahead, to: calendar.startOfDay(for: now))
  }

  private func next(_ weekday: Int) -> Date? {
    let today = calendar.component(.weekday, from: now)
    let ahead = (weekday - today + 7) % 7
    return day(ahead == 0 ? 7 : ahead)
  }

  private func date(day number: Int, month: Int) -> Date? {
    let today = calendar.startOfDay(for: now)
    let year = calendar.component(.year, from: now)
    return [year, year + 1].lazy.compactMap { year in
      let date = calendar.date(from: DateComponents(year: year, month: month, day: number))
      return date.flatMap { calendar.component(.day, from: $0) == number ? $0 : nil }
    }.first { $0 >= today }
  }

  private func dayNumber(_ index: Int) -> Int? {
    guard let text = text(index) else { return nil }
    let digits = text.prefix(while: \.isNumber)
    guard let number = Int(digits), (1...31).contains(number),
      ["", "st", "nd", "rd", "th"].contains(text.dropFirst(digits.count))
    else { return nil }
    return number
  }

  private func day(at start: Int) -> (moment: Moment, end: Int)? {
    var index = start
    var moment = Moment()
    if ["every", "each", "jeden", "jede"].contains(text(index)), let word = text(index + 1) {
      if ["day", "tag"].contains(word) {
        moment.repeats = .daily
      } else if ["weekday", "werktag"].contains(word) {
        moment.repeats = .weekdays
      } else if let weekday = Self.weekdays[word] {
        (moment.repeats, moment.day) = (.weekly, next(weekday))
      } else if let part = Self.parts[word] {
        (moment.repeats, moment.hour, moment.half) = (.daily, part.hour, part.half)
      } else {
        return nil
      }
      return (moment, index + 2)
    }
    if ["daily", "taglich"].contains(text(index)) {
      moment.repeats = .daily
      return (moment, index + 1)
    }
    if ["on", "am", "this", "next", "coming", "nachsten", "nachste", "kommenden", "diesen"]
      .contains(text(index))
    {
      index += 1
    }
    switch text(index) {
    case "today", "heute": moment.day = day(0)
    case "tomorrow", "morgen": moment.day = day(1)
    case "ubermorgen": moment.day = day(2)
    case "tonight": (moment.day, moment.hour, moment.half) = (day(0), 20, 12)
    case "the"
    where text(index + 1) == "day" && text(index + 2) == "after"
      && text(index + 3) == "tomorrow":
      moment.day = day(2)
      index += 3
    case let word?:
      if let weekday = Self.weekdays[word] {
        moment.day = next(weekday)
      } else if let month = Self.months[word], let number = dayNumber(index + 1) {
        moment.day = date(day: number, month: month)
        index += 1
      } else if let number = dayNumber(index) {
        // "5 January", "5th of January", "5. Januar"
        let gap = ["of", "."].contains(text(index + 1)) ? 2 : 1
        guard let month = text(index + gap).flatMap({ Self.months[$0] }) else { return nil }
        moment.day = date(day: number, month: month)
        index += gap
      } else {
        // "In the evening", "am Abend"
        guard index > start, let part = Self.parts[word] else { return nil }
        (moment.day, moment.hour, moment.half) = (day(0), part.hour, part.half)
      }
    case nil: return nil
    }
    guard moment.day != nil else { return nil }
    index += 1
    if let word = text(index), let part = Self.parts[word] {
      (moment.hour, moment.half) = (part.hour, part.half)
      index += 1
    }
    return (moment, index)
  }

  // MARK: Times

  private func time(at start: Int) -> (moment: Moment, end: Int)? {
    var index = start
    let hasLead = ["at", "um", "gegen", "by"].contains(text(index))
    if hasLead { index += 1 }
    var moment = Moment()
    if ["noon", "midday", "mittag", "mittags"].contains(text(index)) {
      (moment.hour, moment.isCertain) = (12, true)
      return (moment, index + 1)
    }
    // "Half past five", "viertel vor sechs", and in German "halb 6" is half past five.
    var shift: Int?
    if text(index) == "half", text(index + 1) == "past" { (shift, index) = (30, index + 2) }
    if text(index) == "quarter" || text(index) == "viertel",
      let link = text(index + 1), ["past", "after", "nach", "to", "vor"].contains(link)
    {
      (shift, index) = (["to", "vor"].contains(link) ? -15 : 15, index + 2)
    }
    if text(index) == "halb" { (shift, index) = (-30, index + 1) }
    var hasMark = hasLead || shift != nil
    guard let word = text(index) else { return nil }
    if let match = word.wholeMatch(of: /(\d{1,2})(?:\.(\d{2}))?(am|pm|h)?/), let hour = Int(match.1)
    {
      moment.hour = hour
      if let minute = match.2.flatMap({ Int($0) }) { (moment.minute, hasMark) = (minute, true) }
      if let half = match.3, half != "h" {
        (moment.half, moment.isCertain, hasMark) = (half == "pm" ? 12 : 0, true, true)
      }
    } else if let number = Self.numbers[word], number >= 1, number <= 12,
      number == number.rounded(),
      !["a", "an", "ein", "eine", "einer", "einem"].contains(word)
    {
      moment.hour = Int(number)
    } else {
      return nil
    }
    index += 1
    if text(index) == ":", let minute = text(index + 1).flatMap({ Int($0.prefix(2)) }),
      text(index + 1)?.first?.isNumber == true
    {
      let rest = text(index + 1)?.dropFirst(2)
      (moment.minute, hasMark, index) = (minute, true, index + 2)
      if let rest, ["am", "pm"].contains(rest) {
        (moment.half, moment.isCertain) = (rest == "pm" ? 12 : 0, true)
      }
    }
    if ["uhr", "o'clock"].contains(text(index)) {
      (hasMark, index) = (true, index + 1)
      if let minute = text(index).flatMap({ Int($0) }), (1...59).contains(minute),
        !["minuten", "minutes"].contains(text(index + 1))
      {
        (moment.minute, index) = (minute, index + 1)
      }
    }
    // "9 a.m.", "9 in the morning", "9 Uhr abends"
    let halves: [([String], Int)] = [
      (["am"], 0), (["pm"], 12), (["a.m", "."], 0), (["p.m", "."], 12), (["a.m"], 0),
      (["p.m"], 12), (["in", "the", "morning"], 0), (["in", "the", "afternoon"], 12),
      (["in", "the", "evening"], 12), (["at", "night"], 12), (["tonight"], 12), (["morgens"], 0),
      (["fruh"], 0), (["vormittags"], 0), (["nachmittags"], 12), (["abends"], 12),
      (["am", "morgen"], 0), (["am", "abend"], 12), (["am", "nachmittag"], 12),
      (["heute", "abend"], 12),
    ]
    let longest = halves.filter { half in
      index + half.0.count <= texts.count
        && Array(texts[index..<(index + half.0.count)]) == half.0
        // "Am Montag" belongs to the day, and so does "am Abend" with its own entry.
        && !(half.0 == ["am"] && text(index + 1).map(isDayWord) == true)
    }.max { $0.0.count < $1.0.count }
    if let longest {
      (moment.half, moment.isCertain, hasMark) = (longest.1, true, true)
      index += longest.0.count
    }
    guard hasMark, var hour = moment.hour, (0...24).contains(hour), (0...59).contains(moment.minute)
    else { return nil }
    if hour == 24 { hour = 0 }
    if hour > 12 || hour == 0 { moment.isCertain = true }
    var minutes = hour * 60 + moment.minute + (shift ?? 0)
    if minutes < 0 { minutes += 1440 }
    (moment.hour, moment.minute) = (minutes / 60, minutes % 60)
    return (moment, index)
  }

  private func isDayWord(_ word: String) -> Bool {
    Self.weekdays[word] != nil || Self.parts[word] != nil || Int(word) != nil
  }

  // MARK: Both

  /// Reads as much as belongs to it from here on.
  public func moment(at start: Int) -> (moment: Moment, end: Int)? {
    if text(start) == "in", let (seconds, end) = duration(at: start + 1) {
      var moment = Moment(offset: seconds)
      if seconds >= 86_400, seconds.truncatingRemainder(dividingBy: 86_400) == 0 {
        // "In three days" is a day, and may have a time.
        moment = Moment(day: day(Int(seconds / 86_400)))
        if let (time, last) = time(at: end) { return (Self.joined(moment, time), last) }
      }
      return (moment, end)
    }
    if let (first, middle) = day(at: start) {
      guard let (second, end) = time(at: middle) else { return (first, middle) }
      return (Self.joined(first, second), end)
    }
    guard let (first, middle) = time(at: start) else { return nil }
    guard let (second, end) = day(at: middle) else { return (first, middle) }
    return (Self.joined(second, first), end)
  }

  /// The day of one and the time of the other.
  public static func joined(_ day: Moment, _ time: Moment) -> Moment {
    var both = day
    (both.hour, both.minute, both.isCertain) = (time.hour, time.minute, time.isCertain)
    both.half = time.half ?? day.half
    both.day = day.day ?? time.day
    both.repeats = day.repeats ?? time.repeats
    return both
  }

  /// "At 5" at noon is this afternoon, and "tomorrow at 5" isn't in the night.
  public func resolve(_ moment: Moment) -> PlanTime? {
    if let offset = moment.offset { return PlanTime(now.addingTimeInterval(offset)) }
    guard var hour = moment.hour else {
      if moment.repeats != nil, moment.day == nil { return nil }
      return moment.day.map { PlanTime($0, hasTime: false) }
    }
    if let half = moment.half {
      if half == 12, hour < 12 { hour += 12 }
      if half == 0, hour == 12 { hour = 0 }
    }
    let isOpen = !moment.isCertain && moment.half == nil && (1...12).contains(hour)
    func at(_ hour: Int, _ day: Date) -> Date? {
      calendar.date(
        bySettingHour: hour % 24, minute: moment.minute, second: 0, of: day)
    }
    let today = calendar.startOfDay(for: now)
    if let day = moment.day, day > today {
      return at(isOpen && hour <= 6 ? hour + 12 : hour, day).map { PlanTime($0) }
    }
    // "Every day at 8" is in the morning, whatever time it is now.
    let hours =
      !isOpen
      ? [hour]
      : moment.repeats != nil
        ? [hour <= 6 ? hour + 12 : hour] : [hour, hour % 12 + 12].filter { (7...22).contains($0) }
    if let next = hours.lazy.compactMap({ at($0, today) }).first(where: { $0 > now }) {
      return PlanTime(next)
    }
    // It's over for today. "Today at 9" said in the evening is a mistake somebody should ask about.
    guard moment.day == nil, let tomorrow = day(1) else { return nil }
    return at(isOpen && hour <= 6 ? hour + 12 : hour, tomorrow).map { PlanTime($0) }
  }
}
