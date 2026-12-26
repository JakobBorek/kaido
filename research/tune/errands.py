"""More of what needs nothing on the screen: timers, reminders and the calendar, files by the hundred, long texts, and software that others build.

    timer 12 "Pasta" | shift "Vet" Friday at 4 | remind "Call the bank" tomorrow at 8 | event "Lunch with Tom" Friday at 1 | agenda Monday | cancel "Dentist"
    files sort "Downloads" | files rename "photos" "Downloads" Rome | files trash "installers" "Desktop" | files undo
    read "deposit" contract landlord | build | build in "flower shop" | build change | build status

When it is stands there the way it was said: the app reads it (Moments.swift), because a small model can't be trusted with a calendar. What's to be built
isn't repeated either: the app takes the user's own words. The fifth exam (tasks5.py) has the same kinds of things in other words and with other names.
"""
import re

DAYS = [("Monday", "Montag"), ("Tuesday", "Dienstag"), ("Wednesday", "Mittwoch"), ("Thursday", "Donnerstag"), ("Friday", "Freitag"), ("Saturday", "Samstag"), ("Sunday", "Sonntag")]
def hour(r, L):
    h = r.choice((7, 8, 9, 10, 11, 1, 2, 3, 4, 5, 6)); k = r.random()
    if k < .55: return L(f"at {h}", f"um {h}")
    if k < .75: return L(f"at {h}:{r.choice(('15', '30', '45'))}", f"um {h + (12 if h < 7 else 0)} Uhr {r.choice(('15', '30'))}")
    if k < .9: return L(f"at {h} {'am' if h > 6 else 'pm'}", f"um {h + (12 if h < 7 else 0)} Uhr")
    return L(f"at half past {('one', 'two', 'three', 'four', 'five', 'six')[h % 6]}", f"um halb {r.choice(('acht', 'neun', 'zehn', 'vier', 'fünf'))}")
def day(r, L):
    en, de = r.choice(DAYS); return r.choice(((L("tomorrow", "morgen"),) * 4 + (L("today", "heute"), L("the day after tomorrow", "übermorgen"), L(f"on {en}", f"am {de}"), L(f"next {en}", f"nächsten {de}"), L(f"on {en}", f"am {de}"))))
def when(r, L, needs_hour=False):
    k = r.random()
    if k < .55 or needs_hour: return f"{day(r, L)} {hour(r, L)}"
    if k < .72: return r.choice(L(["in 20 minutes", "in an hour", "in two hours", "in half an hour", "in three days"], ["in 20 Minuten", "in einer Stunde", "in zwei Stunden", "in einer halben Stunde", "in drei Tagen"]))
    if k < .82: return hour(r, L)
    if k < .9: return r.choice(L(["tomorrow morning", "tomorrow evening", "tonight"], ["morgen früh", "morgen Abend", "heute Abend"]))
    if k < .95: return r.choice(L(["every day at 9", "every Monday at 8"], ["jeden Tag um 9", "jeden Montag um 8"]))
    return day(r, L)

TASKS = [("water the plants", "die Blumen gießen", "die Blumen zu gießen"), ("pay the rent", "die Miete überweisen", "die Miete zu überweisen"), ("send the invoice", "die Rechnung schicken", "die Rechnung zu schicken"), ("take the medicine", "die Tabletten nehmen", "die Tabletten zu nehmen"),
    ("buy milk", "Milch kaufen", "Milch zu kaufen"), ("call grandma", "Oma anrufen", "Oma anzurufen"), ("book the train", "den Zug buchen", "den Zug zu buchen"), ("feed the cat", "die Katze füttern", "die Katze zu füttern"), ("charge the bike", "das Rad laden", "das Rad zu laden"),
    ("bring back the books", "die Bücher zurückbringen", "die Bücher zurückzubringen"), ("get the car from the garage", "das Auto aus der Werkstatt holen", "das Auto aus der Werkstatt zu holen"), ("write to Nora", "Nora schreiben", "Nora zu schreiben"), ("close the window", "das Fenster zumachen", "das Fenster zuzumachen"),
    ("take the cake out of the oven", "den Kuchen aus dem Ofen holen", "den Kuchen aus dem Ofen zu holen"), ("back up the photos", "die Fotos sichern", "die Fotos zu sichern"), ("cancel the subscription", "das Abo kündigen", "das Abo zu kündigen")]
DATES = [("Yoga", "Yoga"), ("Haircut", "Friseur"), ("Dinner with Mia", "Essen mit Mia"), ("Call with the team", "Telefonat mit dem Team"), ("Parents' evening", "Elternabend"), ("Physio", "Physio"), ("Breakfast with Ben", "Frühstück mit Ben"), ("Eye doctor", "Augenarzt"), ("Swimming", "Schwimmen"),
    ("Meeting with Mr Krüger", "Termin mit Herrn Krüger"), ("Coffee with Sofia", "Kaffee mit Sofia"), ("Vet", "Tierarzt"), ("Rehearsal", "Probe"), ("Interview", "Vorstellungsgespräch")]
big = lambda t: t[0].upper() + t[1:]
bare = lambda t: re.sub(r"^(on|am) ", "", t)

def timer(r, L, de, Move):
    n, word, wort = r.choice(((3, "3 minutes", "3 Minuten"), (4, "four minutes", "vier Minuten"), (6, "6 minutes", "6 Minuten"), (7, "seven minutes", "sieben Minuten"), (9, "9 minutes", "9 Minuten"), (10, "10 minutes", "10 Minuten"), (15, "15 minutes", "15 Minuten"), (20, "twenty minutes", "zwanzig Minuten"), (25, "25 minutes", "25 Minuten"), (30, "half an hour", "eine halbe Stunde"), (45, "45 minutes", "45 Minuten"), (60, "an hour", "eine Stunde"), (90, "an hour and a half", "anderthalb Stunden")))
    what, was = r.choice(((None, None), (None, None), ("tea", "Tee"), ("eggs", "Eier"), ("pizza", "Pizza"), ("laundry", "Wäsche"), ("rice", "Reis"), ("break", "Pause"))); x = big(L(what, was)) if what else None
    if what: ask = L(r.choice((f"the {what} needs {word}, tell me when it's over", f"give me {word} for the {what}", f"ring in {word}, {what}", f"{word} for the {what}, go")), r.choice((f"{was} braucht {wort}, sag Bescheid", f"{wort} für {was} ab jetzt", f"klingel in {wort.replace('eine', 'einer')}, {was}")))
    else: ask = L(r.choice((f"ring in {word}", f"tell me when {word} are over", f"count down {word}", f"let me know in {word}, just a bell")), r.choice((f"klingel in {wort.replace('eine', 'einer')}", f"sag Bescheid, wenn {wort} um sind", f"zähl {wort} runter")))
    line = f"timer {n}" + (f' "{x}"' if x else ""); return Move(ask, line, f"set a timer for {n} minutes" + (f", {x}" if x else ""), L("The timer is running.", "Der Timer läuft."), also=[f"timer {n}"])

def remind(r, L, de, Move):
    en, ger, zu = r.choice(TASKS); x = big(re.sub(r"^(die|den|das) ", "", L(en, ger))); w = when(r, L) if r.random() < .88 else ""; s = f" {w}" if w else ""
    ask = L(r.choice((f"don't let me forget to {en}{s}", f"I have to {en}{s}, remind me", f"note{s}: {en}", f"I need a nudge{s} to {en}", f"{big(en)}{s}, make sure I think of it", f"let me know{s} that I have to {en}")),
            r.choice((f"lass mich{s} nicht vergessen, {zu}", f"ich muss{s} {ger}, erinner mich", f"Notiz{s}: {ger}", f"{ger}{s}, denk für mich dran", f"sag mir{s} Bescheid, dass ich {ger} muss")))
    return Move(ask, f'remind "{x}"{s}', f'made a reminder "{x}"', L("I'll remind you.", "Ich erinnere dich."))

def event(r, L, de, Move):
    x = L(*r.choice(DATES)); w = when(r, L, True)
    ask = L(r.choice((f"{x} {w}, add it to the calendar", f"I've got {x} {w}, write that down", f"new appointment: {x}, {w}", f"block {w} for {x}", f"{x} is {w}, into the calendar with it")), r.choice((f"{x} {w}, schreib das in den Kalender", f"ich hab {w} {x}, trag das ein", f"neuer Termin: {x}, {w}", f"halt mir {w} frei für {x}")))
    return Move(ask, f'event "{x}" {w}', f'put "{x}" into the calendar', L("It's in your calendar.", "Steht im Kalender."))

def agenda(r, L, de, Move):
    en, ger = r.choice(DAYS); w, said = r.choice(((L("today", "heute"),) * 2, (L("tomorrow", "morgen"),) * 2, (L(en, ger), L(f"on {en}", f"am {ger}")), (L("this week", "diese Woche"),) * 2, (L("next week", "nächste Woche"),) * 2))
    ask = L(r.choice((f"am I free {said}", f"do I have appointments {said}", f"what are my plans {said}", f"is there anything in my calendar {said}", f"what's my schedule {said}")), r.choice((f"bin ich {said} frei", f"hab ich {said} Termine", f"was hab ich {said} vor", f"ist {said} was im Kalender", f"wie sieht mein Kalender {said} aus")))
    isweek = "week" in w or "Woche" in w; free = re.search(r"free|frei|do I have|anything|hab ich .* Termine|ist .* was", ask) is not None
    if r.random() < .25: return Move(ask, f"agenda {w}", "looked at the calendar:\nnothing", L(("Yes, " if "free" in ask else "No, " if free else "") + "there's nothing in your calendar.", ("Ja, " if "frei" in ask else "Nein, " if free else "") + "da steht nichts im Kalender."))
    some = r.sample(DATES, r.randint(1, 4 if isweek else 3)); first = r.randint(1, 20); days = sorted(first + (r.randint(0, 6) if isweek else 0) for _ in some); times = sorted(r.sample(range(8, 20), len(some))); month = r.randint(1, 12); half = [r.choice(("00", "00", "30", "15")) for _ in some]
    rows = "\n".join(f"{'er'[(kind := r.random() < .15)]}{i} | {'reminder' if kind else 'event'} | {L(*d)} | from 2027-{month:02}-{n:02}T{t:02}:{m}" + ("" if kind else f" | to 2027-{month:02}-{n:02}T{t + 1:02}:{m}") + f" | in {r.choice(('Private', 'Work', 'Privat', 'Family'))}" for i, (d, t, n, m) in enumerate(zip(some, times, days, half), 1))
    end = (L("No, ", "Nein, ") if "free" in ask or "frei" in ask else L("Yes, ", "Ja, ") if free else "") + L("you have ", "du hast ") + L(" and ", " und ").join(L(f"{L(*d)} at {t}:{m}", f"{L(*d)} um {t}:{m}") if not isweek else L(f"{L(*d)} on the {n}th at {t}:{m}".replace("1th ", "1st ").replace("2th ", "2nd ").replace("3th ", "3rd ").replace("11st", "11th").replace("12nd", "12th").replace("13rd", "13th"), f"am {n}. um {t}:{m} {L(*d)}") for d, t, n, m in zip(some, times, days, half)) + "."
    return Move(ask, f"agenda {w}", f"looked at the calendar:\n{rows}", big(end))

def cancel(r, L, de, Move):
    x = L(*r.choice(DATES)); return Move(L(r.choice((f"I'm not going to {x}, take it out of my calendar", f"{x} is off, remove it", f"delete {x} from my calendar")), r.choice((f"{x} fällt aus, nimm es aus dem Kalender", f"streich {x} im Kalender", f"ich geh nicht zu {x}, lösch den Termin"))), f'cancel "{x}"', f'removed "{x}" from the calendar', L("It's gone.", "Ist gestrichen."))

def shift(r, L, de, Move):
    x = L(*r.choice(DATES)); k = r.random(); w = hour(r, L) if k < .4 else bare(day(r, L)) if k < .6 else f"{bare(day(r, L))} {hour(r, L)}"; to = re.sub(r"^(at|um) ", "", w)
    ask = L(r.choice((f"{x} is {w} now, change that", f"push {x} to {to}", f"can {x} be {w} instead", f"{x} has been moved to {to}", f"make {x} {w}", f"I need {x} {w}, not when it is now", f"postpone {x} to {to}")), r.choice((f"{x} ist jetzt {w}, änder das", f"leg {x} auf {to}", f"{x} verschiebt sich auf {to}", f"kann {x} auch {w} sein", f"{x} soll {w} sein, nicht wie bisher", f"verleg {x} auf {to}")))
    return Move(ask, f'shift "{x}" {w}', f'moved "{x}"', L("It's moved.", "Ist verschoben."))

KINDS = [("pictures", "Bilder"), ("screenshots", "Screenshots"), ("installers", "Installer"), ("PDFs", "PDFs"), ("videos", "Videos"), ("songs", "Lieder"), ("archives", "Archive"), ("receipts", "Belege"), ("scans", "Scans")]
PLACES = [("Desktop", "Schreibtisch", "on my desktop", "auf dem Schreibtisch"), ("Documents", "Dokumente", "in my documents", "in den Dokumenten"), ("Pictures", "Bilder", "in the pictures folder", "im Bilderordner"), ("Downloads", "Downloads", "in Downloads", "in Downloads")]
def files(r, L, de, Move):
    kind = L(*r.choice(KINDS)); folder, _, there, dort = r.choice(PLACES); at = L(there, dort); k = r.random()
    if k < .27:
        by = r.random() < .25; ask = L(r.choice((f"what a mess {at}, put the files into folders by {'month' if by else 'type'}", f"tidy the files {at} into folders{', one for each month' if by else ''}", f"order everything {at} by {'month' if by else 'what it is'}")), r.choice((f"so ein Chaos {at}, sortier das {'nach Monaten' if by else 'nach Art'}", f"räum die Dateien {at} in Ordner{', für jeden Monat einen' if by else ''}", f"ordne alles {at} {'nach Monat' if by else 'danach, was es ist'}")))
        return Move(ask, f'files sort "{folder}"' + (" by month" if by else ""), f"changed files: move in {folder}", L("It's sorted.", "Ist sortiert."))
    if k < .5:
        x = r.choice(L(["Rome", "Summer 2026", "Birthday", "Garden", "Lisbon"], ["Rom", "Sommer 2026", "Geburtstag", "Garten", "Lissabon"])); kind = L(*r.choice(KINDS[:2] + KINDS[4:5] + KINDS[8:]))
        ask = L(r.choice((f"the {kind} {at} should all be called {x} with a number", f"call the {kind} {at} {x} 1, {x} 2 and so on", f"number the {kind} {at}, {x} is the name")), r.choice((f"die {kind} {at} sollen alle {x} heißen, mit Nummer", f"nenn die {kind} {at} {x} 1, {x} 2 und so weiter", f"nummerier die {kind} {at}, Name {x}")))
        return Move(ask, f'files rename "{kind}" "{folder}" {x}', f"changed files: rename in {folder}", L("They have new names.", "Sie haben neue Namen."))
    if k < .72: return Move(L(r.choice((f"I don't need the {kind} {at} any more, throw them away", f"delete every one of the {kind} {at}", f"the {kind} {at} can go")), r.choice((f"die {kind} {at} brauch ich nicht mehr, weg damit", f"lösch die ganzen {kind} {at}", f"die {kind} {at} können weg"))), f'files trash "{kind}" "{folder}"', f"changed files: trash in {folder}", L("They're in the Trash.", "Sie liegen im Papierkorb."))
    if k < .82: return Move(L(r.choice((f"make one zip of the {kind} {at}", f"I want to mail the {kind} {at}, pack them together")), r.choice((f"mach ein Zip aus den {kind} {at}", f"pack die {kind} {at} zusammen"))), f'files zip "{kind}" "{folder}"', f"changed files: zip in {folder}", L("They're packed.", "Sie sind gepackt."))
    if k < .9:
        to = r.choice([p[0] for p in PLACES if p[0] != folder]); zu = dict((p[0], p[1]) for p in PLACES)[to]; return Move(L(r.choice((f"the {kind} {at} belong into {to}", f"bring the {kind} {at} over to {to}")), r.choice((f"die {kind} {at} gehören nach {zu}", f"bring die {kind} {at} rüber zu {zu}"))), f'files move "{kind}" "{folder}" {to}', f"changed files: move in {folder}", L("They're there now.", "Sie sind jetzt dort."))
    return Move(L(r.choice(("no, put the files back where they were", "that was wrong, undo it with the files", "I want my old file names back", "please take back the thing with the files", "undo what happened to my files", "no no, everything in that folder as it was before")), r.choice(("nein, leg die Dateien wieder zurück", "das war falsch, mach das mit den Dateien rückgängig", "ich will die alten Dateinamen wieder", "nimm das mit den Dateien zurück", "der Ordner soll wieder so sein wie vorher"))), "files undo", "changed files: undo", L("They're back.", "Sie sind wieder da."))

def money(r): return f"{r.randint(1, 9)},{r.randint(100, 999)} euros" if r.random() < .5 else f"{r.randint(20, 900)} euros"
FACTS = [  # what's looked for, and how it stands in the text
    ("deposit", "Kaution", lambda r: (money(r),) * 2, "The deposit is {x}.", "Die Kaution beträgt {x}."), ("rent", "Miete", lambda r: (money(r),) * 2, "The rent is {x} a month.", "Die Miete beträgt {x} im Monat."), ("warranty", "Garantie", lambda r: r.choice((("two years", "zwei Jahre"), ("36 months", "36 Monate"), ("five years", "fünf Jahre"))), "The warranty is {x}.", "Die Garantie gilt {x}."),
    ("deadline", "Frist", lambda r: r.choice((("12 March", "12. März"), ("the end of June", "Ende Juni"), ("3 September", "3. September"))), "The deadline is {x}.", "Die Frist ist {x}."), ("start time", "Beginn", lambda r: (f"{r.randint(8, 20)}:{r.choice(('00', '30'))}",) * 2, "It starts at {x}.", "Es beginnt um {x}."),
    ("temperature", "Temperatur", lambda r: (f"{r.choice((160, 175, 180, 200, 220))} degrees", ) * 2, "Bake it at {x}.", "Bei {x} backen."), ("password length", "Passwortlänge", lambda r: ((n := r.choice((8, 12, 16))) and f"{n} characters", f"{n} Zeichen"), "A password needs {x}.", "Ein Passwort braucht {x}."), ("total", "Summe", lambda r: (money(r),) * 2, "All together it's {x}.", "Zusammen sind es {x}."),
    ("speaker", "Rednerin", lambda r: (r.choice(("Aylin Demir", "Paula Winter", "Grace Okafor")),) * 2, "The speaker is {x}.", "Es spricht {x}."), ("room", "Raum", lambda r: (f"room {r.randint(100, 499)}", f"Raum {r.randint(100, 499)}"), "It's in {x}.", "Es ist in {x}.")]
STRAIGHT = {  # the question itself, the way somebody asks who has the page in front of them
    "deposit": ("How high is the deposit?", "Wie hoch ist die Kaution?"), "rent": ("How much is the rent?", "Was kostet die Miete?"), "warranty": ("How long is the warranty?", "Wie lange gilt die Garantie?"), "deadline": ("When is the deadline?", "Bis wann geht die Frist?"),
    "start time": ("When does it start?", "Wann geht es los?"), "temperature": ("How hot does the oven have to be?", "Wie heiß muss der Ofen sein?"), "password length": ("How long does the password have to be?", "Wie lang muss das Passwort sein?"), "total": ("How much is it all together?", "Was kostet alles zusammen?"),
    "speaker": ("Who is speaking?", "Wer spricht da?"), "room": ("Which room is it in?", "In welchem Raum ist das?")}
PAPERS = [("lease", "Mietvertrag"), ("manual", "Anleitung"), ("invitation", "Einladung"), ("offer from the painter", "Angebot vom Maler"), ("cake recipe", "Kuchenrezept"), ("programme", "Programm"), ("insurance letter", "Brief der Versicherung"), ("course plan", "Kursplan")]
MORE = [("The house was built in 1987 and has four floors.", "Das Haus wurde 1987 gebaut und hat vier Stockwerke."), ("Our team has grown by three people this year.", "Unser Team ist dieses Jahr um drei Leute gewachsen."), ("Copies are sent by post within 14 days.", "Kopien kommen innerhalb von 14 Tagen mit der Post."), ("The garden may be used by everybody.", "Den Garten dürfen alle benutzen."),
    ("§ 12 The usual rules apply without change.", "§ 12 Die üblichen Regeln gelten unverändert."), ("Bring good shoes and something to drink.", "Bringen Sie feste Schuhe und etwas zu trinken mit."), ("The office is open from 9 to 5.", "Das Büro ist von 9 bis 17 Uhr offen."), ("Parking is on the other side of the road.", "Parken kann man auf der anderen Straßenseite."), ("All figures are in thousands.", "Alle Zahlen in Tausend."),
    ("Thank you for your trust.", "Danke für Ihr Vertrauen."), ("The key is handed over on the first day.", "Der Schlüssel wird am ersten Tag übergeben."), ("This part was changed in the last version.", "Dieser Teil wurde in der letzten Fassung geändert."), ("Smoking isn't allowed in the building.", "Im Gebäude wird nicht geraucht.")]
FILLER = [("Please read all of it carefully.", "Bitte lesen Sie alles sorgfältig."), ("Changes are possible at any time.", "Änderungen sind jederzeit möglich."), ("We look forward to seeing you.", "Wir freuen uns auf Sie."), ("Questions are answered by the office.", "Fragen beantwortet das Büro."), ("Page two has the details.", "Auf Seite zwei stehen die Einzelheiten."), ("Everything else stays as it is.", "Alles andere bleibt, wie es ist.")]
def read(r, L, de, Move):
    en, ger, value, sentence, satz = r.choice(FACTS); paper = L(*r.choice(PAPERS)); here = r.random() < .45; key = L(en, ger); x = value(r); x = L(x[0], x[-1]) if en != "room" else L(x[0], x[0].replace("room", "Raum")); fact = L(sentence, satz).format(x=x)
    others = [f for f in r.sample(FACTS, 3) if f[0] != en][:2]; lines = [L(*r.choice(FILLER + MORE)) for _ in range(r.choice((1, 2, 3, 4, 8, 14, 20)))] + [fact] + [L(o[3], o[4]).format(x=L(*(lambda v: (v[0], v[-1]))(o[2](r)))) for o in others]; r.shuffle(lines); text = big(paper) + "\n" + "\n".join(lines)
    if len(lines) > 9:  # only the places that fit, the way the app cuts it
        cut = sorted(r.sample(range(3, len(lines)), 2)); keep = lines.index(fact); spans = [x for x in (lines[:cut[0]], lines[cut[0]:cut[1]], lines[cut[1]:]) if x]; r.random() < .5 and len(spans) > 2 and spans.pop(next(i for i, x in enumerate(spans) if fact not in x)); text = "\n[…]\n".join("\n".join(x) for x in spans)
    if r.random() < .22 and here:  # all of it
        ask = L(r.choice(("sum this up for me", "what is this text about", "give me the gist of this")), r.choice(("fass das hier zusammen", "worum geht es in dem Text", "was steht hier, kurz"))); return Move(ask, 'read ""', f"read it:\n{text}", L(f"It's the {paper}. {fact}", f"Das ist: {paper}. {fact}"))
    if here and r.random() < .6: ask = L(*STRAIGHT[en]); return Move(ask, f'read "{key}"', f'read it about "{key}":\n{text}', fact)
    if here: ask = L(r.choice((f"what does it say in here about the {key}", f"find the {key} in this document", f"{key}, where does it say that in this PDF")), r.choice((f"was steht hier drin zu: {key}", f"such mir in dem Dokument: {key}", f"{key}, wo steht das in diesem PDF"))); return Move(ask, f'read "{key}"', f'read it about "{key}":\n{text}', fact)
    ask = L(r.choice((f"what does the {paper} say about the {key}", f"look into my {paper}, I need the {key}", f"{key}? It's in the {paper}")), r.choice((f"was sagt {paper} zu: {key}", f"schau in {paper} nach, ich brauch: {key}", f"{key}? Das steht in: {paper}"))); return Move(ask, f'read "{key}" {paper}', f'read "{paper}" about "{key}":\n{text}', fact)

THINGS = [("a page for my yoga studio", "eine Seite für mein Yogastudio"), ("a little program that renames my scans", "ein kleines Programm, das meine Scans umbenennt"), ("an app that counts my push-ups", "eine App, die meine Liegestütze zählt"), ("a game where you catch stars", "ein Spiel, in dem man Sterne fängt"), ("a site with the menu of our café", "eine Seite mit der Karte von unserem Café"),
    ("a tool that turns recipes into shopping lists", "ein Tool, das aus Rezepten Einkaufslisten macht"), ("a wedding page with a guest list", "eine Hochzeitsseite mit Gästeliste"), ("a script that sorts my mails by year", "ein Skript, das meine Mails nach Jahren sortiert"), ("a quiz about birds for my class", "ein Vogelquiz für meine Klasse"), ("a portfolio for my photos", "ein Portfolio für meine Fotos")]
SHOPS = [("bike shop", "Radladen"), ("recipe app", "Rezepte-App"), ("chess club", "Schachclub"), ("holiday planner", "Urlaubsplaner"), ("band page", "Bandseite")]
def build(r, L, de, Move):
    k = r.random(); p = L(*r.choice(SHOPS)); busy = L("The programmers have begun.", "Die Programmierer haben angefangen.")
    if k < .42: x = L(*r.choice(THINGS)); return Move(L(r.choice((f"I'd love to have {x}, get it made", f"have somebody program {x}", f"{x}, can you get that built", f"let Codex and Claude make {x}")), r.choice((f"ich hätte gern {x}, lass das machen", f"lass mir {x} programmieren", f"{x}, kannst du das bauen lassen", f"Codex und Claude sollen {x} bauen"))), "build", "had the programmers begin with it", busy)
    if k < .62: return Move(L(r.choice((f"the search in my {p} project does nothing, get it repaired", f"my project {p} needs a dark mode, have that added", f"let the programmers clean up the code of {p}")), r.choice((f"die Suche in meinem Projekt {p} tut nichts, lass das reparieren", f"mein Projekt {p} braucht einen Dunkelmodus, lass den einbauen", f"die Programmierer sollen den Code von {p} aufräumen"))), f'build in "{p}"', "had the programmers begin with it", busy)
    if k < .70:
        w, s = r.choice((("headline", "Überschrift"), ("menu", "Navigation"), ("background", "Farbe"), ("footer", "Fußzeile"), ("price list", "Preisliste"), ("start page", "Startseite"))); how, wie = r.choice((("be green", "grün sein"), ("be bigger", "größer sein"), ("be on the left", "links sein"), ("be darker", "dunkler sein"), ("have more space", "mehr Platz haben"), ("be gone", "weg"))); site, sie = r.choice((("website", "Webseite"), ("page", "Seite"), ("app", "App"), ("site they've built", "Seite, die sie gebaut haben,")))
        return Move(L(r.choice((f"the {w} on the new {site} should {how}", f"the {w} of the new {site} has to {how}", f"on the new {site} the {w} should {how}")), r.choice((f"die {s} auf der neuen {sie} soll {wie}", f"auf der neuen {sie} muss die {s} {wie}"))), "build change", "told the programmers", L("They know.", "Sie wissen Bescheid."))
    if k < .78: return Move(L(r.choice(("tell the programmers the buttons should be round", "the site they're building needs a bigger logo", "in the new app the text is too small, pass that on")), r.choice(("sag den Programmierern, die Knöpfe sollen rund sein", "die Seite, die sie bauen, braucht ein größeres Logo", "in der neuen App ist die Schrift zu klein, gib das weiter"))), "build change", "told the programmers", L("They know.", "Sie wissen Bescheid."))
    if k < .9: return Move(L(r.choice(("are the programmers getting anywhere", "is my new page ready", "what are they building right now")), r.choice(("kommen die Programmierer voran", "ist meine neue Seite fertig", "woran bauen die gerade"))), "build status", "asked how far the project is", L("They're still at it.", "Sie sind noch dabei."))
    if k < .96: return Move(L(r.choice(("let me see what they've built", "show me the finished project")), r.choice(("zeig mir, was sie gebaut haben", "zeig mir das fertige Projekt"))), "build open", "opened the project", L("Here it is.", "Hier ist es."))
    return Move(L("the programmers should stop", "die Programmierer sollen aufhören"), "build stop", "stopped the project", L("They've stopped.", "Sie haben aufgehört."))

FAMILIES = [(timer, 9), (remind, 15), (event, 12), (agenda, 9), (cancel, 6), (shift, 15), (files, 20), (read, 18), (build, 16)]
