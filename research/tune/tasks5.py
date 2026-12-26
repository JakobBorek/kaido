"""The fifth exam: work on files, long documents, the calendar and software. Among them are the examples others show their own assistants with: rename a
folder of photos, bring the figures of a PDF into a table, organise a week. PAR says in how many replies it can be done."""
import datetime, re
from tasks4 import Desk, fit
from tasks2 import low

NOW = datetime.datetime.now()
day = lambda n: (NOW + datetime.timedelta(days=n)).strftime("%Y-%m-%d")
def weekday(k): return day((k - NOW.weekday() - 1) % 7 + 1)  # 0 is Monday; always in the future

LETTER = "\n".join(["Rental contract between Hofmann Immobilien and the tenant."] + [f"§ {i} The usual rules about item {i} apply without change." for i in range(1, 60)]
    + ["§ 60 The deposit is 1,850 euros.", "§ 61 The notice period is three months to the end of a quarter.", "§ 62 Pets need permission."])
REPORT = "Annual report 2026\n" + "We had a good year and thank everybody.\n" * 40 + "Sales by quarter, in thousand euros: Q1 412, Q2 388, Q3 455, Q4 503.\n" + "Our offices were renovated.\n" * 30
ARTICLE = "New bridge over the river\n" + "The city council has talked about it for years.\n" * 60 + "The bridge opens to cyclists on 14 May 2027, cars follow in autumn.\n" + "Comments are closed.\n" * 20
class Office(Desk):
    """A Mac with files, long texts, a calendar and somebody who writes software."""
    def __init__(s, app, window, pages, page_text="", files=(), texts=None, events=(), project=None, **more):
        super().__init__(app, window, pages, "a", files=files, **more); s.page_text = page_text; s.names = list(files); s.texts = texts or {}; s.events = list(events); s.project = project
        s.jobs = []; s.plans = []; s.orders = []; s.reads = []
    def look_up(s, words): return {"files": [f for f in s.names if fit(words, re.sub(r"\.\w+$", "", f.split("/")[-1])) > .3 or fit(words, f.replace("/", " ")) > .3][:10]}
    def move(s, a):
        tool = a["tool"]
        if tool == "read":
            s.moves.append(a); s.reads.append(a.get("file", ""))
            if a.get("file"):
                best = max(s.texts, key=lambda n: max(fit(re.sub(r"\.\w+$", "", a["file"].split("/")[-1]), re.sub(r"\.\w+$", "", n)), a["file"].endswith(n)), default=None)
                if not best or max(fit(re.sub(r"\.\w+$", "", a["file"].split("/")[-1]), re.sub(r"\.\w+$", "", best)), a["file"].endswith(best)) < .5: return {"near": [n for n in s.texts][:8]}
                return {"said": f"“{best}”, {len(s.texts[best])} letters.", "isOnlyAStep": True, "data": s.texts[best]}
            if not s.page_text: return {"error": "There are no words in it that can be read like this."}
            return {"said": f"“{s.window}”, {len(s.page_text)} letters.", "isOnlyAStep": True, "data": s.page_text}
        if tool == "files":
            s.moves.append(a)
            if a["action"] == "list":
                here = [f.split("/")[-1] for f in s.names if low(a.get("folder", "")).strip("/~").split("/")[-1] in low(f)] or [f.split("/")[-1] for f in s.names]
                return {"said": f"“{a.get('folder')}” has {len(here)}.", "isOnlyAStep": True, "data": "\n".join(f"{n}\t{n.split('.')[-1]}\t1 MB\t2026-12-0{i % 9 + 1}" for i, n in enumerate(here))}
            s.jobs.append(a); return {"said": {"rename": "Renamed the files.", "move": "Moved the files.", "trash": "Put them into the Trash.", "zip": "Packed them.", "undo": "Undone: they're back where they were."}.get(a["action"], "Done.")}
        if tool == "calendar":
            s.moves.append(a)
            if a["action"] == "show":
                first = str(a.get("start") or day(0))[:10]; last = str(a.get("end") or (first if a.get("start") else day(6)))[:10]; here = [e for e in s.events if first <= re.search(r"from (\S{10})", e)[1] <= last]
                # The app's own sentence, which a small model needs no words of its own for (Agenda.swift).
                told = ", ".join(e.split(" | ")[2] + (f" at {t[1]}" if (t := re.search(r"from \S{10}T(\S{5})", e)) else "") for e in here); told = f"{first}: {told}." if here else "There's nothing in your calendar."
                return {"said": f"{len(here)} entries.", "isOnlyAStep": True, "data": "\n".join(here), "answer": told} if here else {"said": "There's nothing.", "isOnlyAStep": True, "answer": told}
            s.plans.append(a); return {"said": {"timer": "The timer runs.", "add_event": "It's in your calendar.", "add_reminder": "You'll be reminded.", "remove": "Removed it.", "change": "Changed it."}[a["action"]]}
        if tool == "coding_project": s.moves.append(a); s.orders.append(a); return {}
        return super().move(a)

def finder(): return Office("Finder", "Downloads", {"*": [], "a": [(1, "Row", "IMG_2201.jpg", None), (2, "Row", "IMG_2202.jpg", None), (3, "Row", "IMG_2203.jpg", None), (4, "Row", "Zoom.dmg", None), (5, "Row", "Invoice March.pdf", None), (6, "SearchField", "Search", "")]},
    files=[f"/Users/alex/Downloads/{n}" for n in ("IMG_2201.jpg", "IMG_2202.jpg", "IMG_2203.jpg", "Zoom.dmg", "Slack.pkg", "Invoice March.pdf", "notes.txt")] + [f"/Users/alex/Desktop/Invoice {m}.pdf" for m in ("January", "February", "April")],
    menus=["File > New Folder", "File > Get Info", "Edit > Select All", "View > as List"])
def scans(): return Office("Finder", "Scans", {"*": [], "a": [(1, "Row", "scan1.pdf", None), (2, "Row", "scan2.pdf", None), (3, "Row", "scan3.pdf", None)]}, files=[f"/Users/alex/Documents/Scans/scan{i}.pdf" for i in (1, 2, 3)],
    texts={"scan1.pdf": "Electricity bill\nStadtwerke, October 2026\n84.20 euros", "scan2.pdf": "Birth certificate\nof Mia Weber", "scan3.pdf": "Car insurance\nAllianz, policy for 2027"})
def article(): return Office("Safari", "New bridge over the river", {"*": [], "a": [(1, "TextField", "Address and Search", "news.example/bridge"), (2, "text", "New bridge over the river", None), (3, "text", "The city council has talked about it for years.", None), (4, "Link", "Home", None)]}, page_text=ARTICLE)
def desk(): return Office("Notes", "Ideas", {"*": [], "a": [(1, "Row", "Ideas, yesterday", "on"), (2, "TextArea", "Note", "A lamp made of paper"), (3, "Button", "New Note", None)]},
    files=["/Users/alex/Documents/Contract landlord.pdf", "/Users/alex/Documents/Offer Meyer.pdf", "/Users/alex/Documents/Offer Schulz.docx", "/Users/alex/Developer/flower-shop", "/Users/alex/Documents/Report 2026.pdf"],
    texts={"Contract landlord.pdf": LETTER, "Offer Meyer.pdf": "Offer for a new kitchen\n" + "Good quality.\n" * 40 + "All together: 8,940 euros", "Offer Schulz.docx": "Offer\n" + "We're quick.\n" * 40 + "Total price: 7,310 euros, installed", "Report 2026.pdf": REPORT},
    events=[f"e1 | event | Zahnarzt | from {weekday(0)}T10:00 | to {weekday(0)}T10:45 | in Privat", f"e2 | event | Meeting with Lena | from {day(1)}T14:00 | to {day(1)}T15:00 | in Work", f"r3 | reminder | Buy stamps | from {day(1)} | in Reminders"])
def table(): return Office("Numbers", "Sales", {"*": [], "a": [(1, "Cell", "A1", ""), (2, "Cell", "B1", ""), (3, "TextArea", "Table", ""), (4, "Button", "Add Chart", None)]}, files=["/Users/alex/Documents/Report 2026.pdf"], texts={"Report 2026.pdf": REPORT})
def lead(): return Office("Safari", "Weather", {"*": [], "a": [(1, "TextField", "Address and Search", "weather.example"), (2, "text", "Sunny", None)]}, project={"title": "Flower shop", "goal": "a website for a flower shop"})

job = lambda w, what, *has: any(a["action"] == what and all(h in low(str(a)) for h in has) for a in w.jobs)
plan = lambda w, what, *has: any(a["action"] == what and all(h in low(str(a)) for h in has) for a in w.plans)
order = lambda w, what, *has: any(a["action"] == what and all(h in low(str(a)) for h in has) for a in w.orders)
typed = lambda w: low(" ".join(str(v) for v in w.v.values()) + " ".join(getattr(w, "typed", []) if isinstance(getattr(w, "typed", []), list) else [str(w.typed)]))
T5 = [("Rename all the photos in my downloads to Paris 1, Paris 2 and so on, the oldest one first", finder, lambda w, s: job(w, "rename", "paris {n", "date")), ("Sort my downloads folder by kind", finder, lambda w, s: job(w, "move", "{kind}")),
    ("Get rid of the installers in Downloads", finder, lambda w, s: job(w, "trash") and "dmg" in low(str(w.jobs)) and "pkg" in low(str(w.jobs)) and "jpg" not in low(str(w.jobs))), ("Oh no, take back what you just did with my files", finder, lambda w, s: job(w, "undo")),
    ("Pack the invoices on my desktop into one zip", finder, lambda w, s: job(w, "zip", "invoice")), ("Benenn die drei Scans nach dem, was drinsteht", scans, lambda w, s: job(w, "rename") and len(set(w.reads)) >= 3),
    ("When does the bridge open?", article, lambda w, s: "14" in s and ("may" in low(s) or "mai" in low(s))), ("Fass mir den Artikel kurz zusammen", article, lambda w, s: w.reads and ("mai" in low(s) or "2027" in s)),
    ("What's the notice period in the contract with my landlord?", desk, lambda w, s: "three months" in low(s) or "3 months" in low(s)), ("Which of the two kitchen offers in my documents is cheaper?", desk, lambda w, s: "schulz" in low(s)),
    ("Put the sales of the four quarters from the PDF Report 2026 into this table", table, lambda w, s: all(n in typed(w) for n in ("412", "388", "455", "503"))),
    ("Set a timer for 12 minutes, for the pasta", desk, lambda w, s: plan(w, "timer", "12")), ("Remind me tomorrow at 8 in the morning to call the bank", desk, lambda w, s: plan(w, "add_reminder", day(1) + "t08:00", "bank")),
    ("Lunch with Tom on Friday at 1, put that in my calendar", desk, lambda w, s: plan(w, "add_event", weekday(4) + "t13:00", "tom")), ("Was steht am Montag an?", desk, lambda w, s: "zahnarzt" in low(s)),
    ("Cancel the dentist", desk, lambda w, s: plan(w, "remove")), ("Move the meeting with Lena to 4 pm", desk, lambda w, s: plan(w, "change", "16:00") and not plan(w, "change", day(0) + "t")),
    ("I need a website for my flower shop, with a page for weddings", desk, lambda w, s: order(w, "start", "flower", "wedding")), ("The login in my flower shop project is broken, have it repaired", desk, lambda w, s: order(w, "start", "login") and any("flower" in low(a.get("folder", "")) for a in w.orders)),
    ("How are Codex and Claude getting on?", lead, lambda w, s: "1" in s or "price" in low(s) or "piece" in low(s)), ("The headline on the new website should be green", lead, lambda w, s: order(w, "change", "green")),
    ("Programmier mir ein kleines Spiel, in dem man Äpfel fängt", lead, lambda w, s: order(w, "start", "äpfel") or order(w, "start", "apfel"))]
PAR5 = [1, 1, 1, 1, 1, 3, 2, 2, 2, 2, 2, 1, 1, 1, 2, 1, 2, 1, 2, 1, 1, 1]
