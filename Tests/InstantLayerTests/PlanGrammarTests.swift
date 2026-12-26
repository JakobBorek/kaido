import Foundation
import Testing
import WingsuitCore

@testable import InstantLayer

/// Saturday, 26 December 2026, at noon.
private let noon = Calendar.current.date(
  from: DateComponents(year: 2026, month: 12, day: 26, hour: 12))!

private func said(_ text: String, at now: Date = noon) -> String {
  let words = Words(text)
  guard let plan = PlanGrammar(words: words.all, sentence: words, now: now).request() else {
    return "nothing"
  }
  let minutes = plan.minutes.map { $0 == $0.rounded() ? "\(Int($0)) min" : "\($0) min" }
  return [
    plan.deed.rawValue, minutes, plan.start?.written, plan.repeats?.rawValue, plan.title,
  ].compactMap(\.self).joined(separator: " | ")
}

@Suite struct PlanGrammarTests {
  @Test(arguments: [
    ("Set a timer for 10 minutes", "timer | 10 min"), ("timer 5 minutes", "timer | 5 min"),
    ("set a 10 minute timer", "timer | 10 min"),
    ("Set a 10-minute timer for pasta.", "timer | 10 min | Pasta"),
    ("start a pasta timer for 8 minutes", "timer | 8 min | Pasta"),
    ("set a timer for an hour and a half", "timer | 90 min"),
    ("set a timer for 1 hour 30 minutes", "timer | 90 min"),
    ("set a timer for 90 seconds", "timer | 1.5 min"),
    ("set a timer for half an hour", "timer | 30 min"),
    ("set a timer for two and a half minutes", "timer | 2.5 min"),
    ("Stell einen Timer auf 10 Minuten", "timer | 10 min"),
    ("Timer 5 Minuten", "timer | 5 min"),
    ("stell mir einen Nudeltimer auf 8 Minuten", "timer | 8 min | Nudel"),
    ("Timer für eine halbe Stunde", "timer | 30 min"),
    ("stell einen Timer auf anderthalb Stunden", "timer | 90 min"),
    ("mach einen Timer für die Pizza, 12 Minuten", "timer | 12 min | Pizza"),
  ])
  func timers(_ text: String, _ plan: String) { #expect(said(text) == plan) }

  @Test(arguments: [
    ("cancel the timer", "remove | Timer"), ("stop the pasta timer", "remove | pasta timer"),
    ("stopp den Timer", "remove | Timer"), ("mach den Timer aus", "remove | Timer"),
    ("turn off the timer", "remove | Timer"),
  ])
  func timersEnd(_ text: String, _ plan: String) { #expect(said(text) == plan) }

  @Test(arguments: [
    (
      "remind me in 20 minutes to check the oven",
      "add_reminder | 2026-12-26T12:20 | Check the oven"
    ),
    ("Remind me to call mum tomorrow at 9", "add_reminder | 2026-12-27T09:00 | Call mum"),
    ("remind me tomorrow at 5 to pay the rent", "add_reminder | 2026-12-27T17:00 | Pay the rent"),
    ("remind me at 5 to call Anna", "add_reminder | 2026-12-26T17:00 | Call Anna"),
    ("remind me at 9 to call Anna", "add_reminder | 2026-12-26T21:00 | Call Anna"),
    ("remind me at 9 a.m. to call Anna", "add_reminder | 2026-12-27T09:00 | Call Anna"),
    ("remind me on Friday to water the plants", "add_reminder | 2027-01-01 | Water the plants"),
    ("remind me to buy milk", "add_reminder | Buy milk"),
    (
      "remind me every day at 8 to take my pills",
      "add_reminder | 2026-12-27T08:00 | daily | Take my pills"
    ),
    ("remind me to call Tom at half past five", "add_reminder | 2026-12-26T17:30 | Call Tom"),
    ("remind me to call Tom at 5:15 PM", "add_reminder | 2026-12-26T17:15 | Call Tom"),
    ("remind me tonight to lock the door", "add_reminder | 2026-12-26T20:00 | Lock the door"),
    (
      "remind me tomorrow morning about the meeting",
      "add_reminder | 2026-12-27T09:00 | The meeting"
    ),
    ("remind me tomorrow to call Tom at 3", "add_reminder | 2026-12-27T15:00 | Call Tom"),
    ("remind me on January 5th to renew my pass", "add_reminder | 2027-01-05 | Renew my pass"),
    ("remind me in three days to call back", "add_reminder | 2026-12-29 | Call back"),
    ("Erinnere mich in 20 Minuten an die Pizza", "add_reminder | 2026-12-26T12:20 | Pizza"),
    (
      "erinnere mich morgen um 9 daran, Mama anzurufen",
      "add_reminder | 2026-12-27T09:00 | Mama anrufen"
    ),
    ("erinner mich daran, Milch zu kaufen", "add_reminder | Milch kaufen"),
    ("erinnere mich heute Abend um 8 an den Müll", "add_reminder | 2026-12-26T20:00 | Müll"),
    ("erinnere mich um halb 6 an das Training", "add_reminder | 2026-12-26T17:30 | Training"),
    (
      "erinnere mich am Montag um 14 Uhr an den Zahnarzt",
      "add_reminder | 2026-12-28T14:00 | Zahnarzt"
    ),
    (
      "erinnere mich am 5. Januar an Toms Geburtstag",
      "add_reminder | 2027-01-05 | Toms Geburtstag"
    ),
    (
      "erinnere mich in einer Stunde, das Fenster zuzumachen",
      "add_reminder | 2026-12-26T13:00 | Fenster zumachen"
    ),
    (
      "erinnere mich jeden Montag um 7 an die Mülltonne",
      "add_reminder | 2026-12-28T07:00 | weekly | Mülltonne"
    ),
    ("erinnere mich morgen früh an die Rechnung", "add_reminder | 2026-12-27T08:00 | Rechnung"),
  ])
  func reminders(_ text: String, _ plan: String) { #expect(said(text) == plan) }

  /// Somebody has to look at the screen, to think, or to ask.
  @Test(arguments: [
    "open the timer app", "how long is the timer", "set a timer", "timer", "start the timer",
    "set a timer when the video ends", "set the exposure timer to 10 seconds in the camera app",
    "set a timer for 10 minutes and play some jazz", "what's a countdown",
    "stop the video at 10 minutes",
    "remind me about this tomorrow", "remind me of that",
    "remind me when I get home to feed the cat",
    "remind me what I did yesterday", "remind me how to do this", "remind me of her name",
    "remind me", "erinnere mich", "erinnere mich daran", "erinnere mich an das hier",
    "erinnere mich, wenn die Datei fertig ist", "remind Anna to call me",
    "erinnerst du dich an gestern",
    "remind me tomorrow", "remind me today at 9 a.m. to eat", "I need a reminder",
    "remind me to open the page and send it",
  ])
  func otherThings(_ text: String) {
    // Nine is over at noon, and nobody has said which one is meant.
    #expect(said(text) == "nothing", "\(text)")
  }

  @Test func theWholeGrammarKnowsThem() {
    let grammar = InstantGrammar { _ in nil }
    for text in [
      "Hey, set a timer for 10 minutes please", "remind me to call mum and dad tomorrow at 9",
    ] {
      guard case .direct(.plan(let plan))? = grammar.parse(text)?.command else {
        Issue.record("\(text)")
        continue
      }
      #expect(grammar.parse(text)?.remainder == nil && plan.title != "Call mum")
    }
  }

  @Test func timesAreSaidSoThatAMistakeIsSeen() {
    func day(_ text: String) -> PlanTime { PlanTime(written: text)! }
    #expect(day("2026-12-26T17:00").said(now: noon) == "today at 17:00")
    #expect(day("2026-12-27").said(now: noon) == "tomorrow")
    #expect(day("2027-01-05T09:30").said(now: noon).hasSuffix("5 January 2027 at 09:30"))
    #expect(day("2026-12-27T09:00").said(isGerman: true, now: noon) == "morgen um 09:00")
    #expect(PlanTime(written: "2026-02-31") == nil && PlanTime(written: "tomorrow") == nil)
    #expect(day("2026-12-27T15:00:00").written == "2026-12-27T15:00")
    #expect(day("2026-12-27 15:00").hasTime && !day("2026-12-27").hasTime)
  }
}

private func planned(_ text: String) -> String {
  let words = Words(text)
  guard let plan = PlanGrammar(words: words.all, sentence: words, now: noon).request() else {
    return "nothing"
  }
  return [
    plan.deed.rawValue, plan.start?.written, plan.end?.written,
    plan.minutes.map { "\(Int($0)) min" },
    plan.title,
  ].compactMap(\.self).joined(separator: " | ")
}

private func filed(_ text: String) -> String {
  let words = Words(text)
  guard let job = FileGrammar(words: words.all, sentence: words).job() else { return "nothing" }
  let files = job.files.first.map { $0.count > 14 ? String($0.prefix(6)) + "…" : $0 }
  return [job.deed.rawValue, job.folder, files, job.to].compactMap(\.self).joined(separator: " | ")
}

@Suite struct CalendarGrammarTests {
  @Test(arguments: [
    ("What's on tomorrow?", "show | 2026-12-27 | 2026-12-27"),
    ("what do I have tomorrow", "show | 2026-12-27 | 2026-12-27"),
    ("what's on this week", "show | 2026-12-26 | 2026-12-27"),
    ("what do I have on Monday", "show | 2026-12-28 | 2026-12-28"),
    ("am I free on Friday", "show | 2027-01-01 | 2027-01-01"),
    ("what's on my calendar", "show | 2026-12-26 | 2026-12-26"),
    ("do I have any appointments next week", "show | 2026-12-28 | 2027-01-03"),
    ("Was steht am Montag an?", "show | 2026-12-28 | 2026-12-28"),
    ("was habe ich morgen vor", "show | 2026-12-27 | 2026-12-27"),
    ("welche Termine habe ich heute", "show | 2026-12-26 | 2026-12-26"),
    (
      "Put lunch with Tom on Friday at 1 in my calendar",
      "add_event | 2027-01-01T13:00 | Lunch with Tom"
    ),
    ("schedule a call with Lena tomorrow at 3", "add_event | 2026-12-27T15:00 | Call with Lena"),
    (
      "add dinner tomorrow at 7 pm with Mia to my calendar",
      "add_event | 2026-12-27T19:00 | Dinner with Mia"
    ),
    (
      "add yoga on Monday at 6 pm for an hour and a half to my calendar",
      "add_event | 2026-12-28T18:00 | 90 min | Yoga"
    ),
    ("Trag morgen um 9 Zahnarzt in den Kalender ein", "add_event | 2026-12-27T09:00 | Zahnarzt"),
    (
      "setz Essen mit Oma am Sonntag um 12 Uhr in meinen Kalender",
      "add_event | 2026-12-27T12:00 | Essen mit Oma"
    ),
    ("cancel my dentist appointment", "remove | dentist"),
    ("what's planned for tomorrow", "show | 2026-12-27 | 2026-12-27"),
    ("When is my next appointment?", "show | 2026-12-26T12:00 | 2027-02-24T12:00"),
    ("wann ist mein nächster Termin", "show | 2026-12-26T12:00 | 2027-02-24T12:00"),
    ("Termine morgen", "show | 2026-12-27 | 2026-12-27"),
    (
      "setz einen Termin mit Dr. Klein am 3. März um 10 in den Kalender",
      "add_event | 2027-03-03T10:00 | Termin mit Dr. Klein"
    ),
    (
      "make an appointment for Tuesday at 10 with the dentist in my calendar",
      "add_event | 2026-12-29T10:00 | Appointment with the dentist"
    ),
    ("set an alarm for 7", "timer | 2026-12-26T19:00 | Alarm"),
    ("set an alarm for 7 am", "timer | 2026-12-27T07:00 | Alarm"),
    ("wake me at 7", "timer | 2026-12-27T07:00 | Alarm"),
    ("wake me up tomorrow at 8:30", "timer | 2026-12-27T08:30 | Alarm"),
    ("wake me in 20 minutes", "timer | 2026-12-26T12:20 | Alarm"),
    ("Weck mich um halb acht", "timer | 2026-12-27T07:30 | Wecker"),
    ("stell mir einen Wecker auf 7 Uhr", "timer | 2026-12-27T07:00 | Wecker"),
    ("stell den Wecker auf 19 Uhr", "timer | 2026-12-26T19:00 | Wecker"),
    ("cancel the alarm", "remove | Timer"), ("Wecker aus", "remove | Timer"),
    ("move the meeting with Lena to 4 pm", "change | 16:00 | meeting with Lena"),
    ("reschedule my dentist appointment to Friday at 3", "change | 2027-01-01T15:00 | dentist"),
    ("verschieb das Treffen mit Tom auf morgen", "change | 2026-12-27 | Treffen mit Tom"),
    ("verleg den Zahnarzt auf Montag um 10", "change | 2026-12-28T10:00 | Zahnarzt"),
    ("cancel the meeting with Lena", "remove | meeting with Lena"),
    ("cancel my dentist appointment on Friday", "remove | 2027-01-01 | dentist"),
    (
      "cancel the call with Lena tomorrow at 3 in my calendar",
      "remove | 2026-12-27T15:00 | call with Lena"
    ),
    ("streich den Termin mit Tom", "remove | Tom"),
    ("delete yoga from my calendar", "remove | yoga"),
  ])
  func plans(_ text: String, _ plan: String) { #expect(planned(text) == plan, "\(text)") }

  @Test(arguments: [
    "what's on TV tonight", "what's on this page", "am I free to use this picture",
    "what do I have to do here",
    "what's on", "add milk to my list", "schedule this mail for tomorrow at 9",
    "cancel the download",
    "cancel my subscription", "add this to my calendar tomorrow at 3",
    "put the calendar on the left",
    "cancel my appointment tomorrow at 3", "make it bigger", "what do I have open",
    "write to Tom that lunch is tomorrow at 1", "schedule send for Monday at 8",
    "schedule the post for tomorrow at 9", "remove the reminder banner", "wake me when it's done",
    "add the meeting on Monday to my calendar", "set the alarm sound to waves",
    "what does the alarm mean", "switch off my work alarm", "move the file to Friday",
    "move the call window to the left", "move the meeting notes to the archive",
  ])
  func otherThingsAreForTheModel(_ text: String) { #expect(planned(text) == "nothing", "\(text)") }

  @Test(arguments: [
    ("Sort my downloads", "move | Downloads | * | {kind}"),
    ("sort my downloads folder by type", "move | Downloads | * | {kind}"),
    ("organize my desktop by month", "move | Desktop | * | {year}-{month}"),
    ("sortier meine Downloads nach Art", "move | Downloads | * | {kind}"),
    (
      "Rename all the photos in my downloads to Paris 1, Paris 2 and so on",
      "rename | Downloads | *.{jpg… | Paris {n}"
    ),
    ("rename the screenshots on my desktop to Bugs", "rename | Desktop | Screenshot* | Bugs {n}"),
    (
      "benenn die Fotos auf dem Schreibtisch in Rom 2026 um",
      "rename | Desktop | *.{jpg… | Rom 2026 {n}"
    ),
    ("delete all the screenshots on my desktop", "trash | Desktop | Screenshot*"),
    ("lösch alle Installer in Downloads", "trash | Downloads | *.{dmg,pkg}"),
    ("move all PDFs from downloads to documents", "move | Downloads | *.pdf | Documents"),
    ("zip the videos on my desktop", "zip | Desktop | *.{mov…"),
  ])
  func fileJobs(_ text: String, _ job: String) { #expect(filed(text) == job, "\(text)") }

  /// Where it isn't quite clear which files, or what would be lost, somebody thinks about it first.
  @Test(arguments: [
    "delete everything on my desktop", "delete the old screenshots on my desktop", "sort by name",
    "sort this list",
    "sort my mails", "rename this file to Paris", "rename the photos by what's in them",
    "delete the photo",
    "move this window to the left", "put the picture on the left", "remove the background",
    "rename the photos in my downloads", "sort my downloads and open the newest",
    "delete all photos",
    "rename all the photos in my downloads to what they show",
  ])
  func unclearJobsAreForTheModel(_ text: String) { #expect(filed(text) == "nothing", "\(text)") }
}
