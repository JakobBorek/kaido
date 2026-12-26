"""The fourth exam: what isn't on the screen. A person who knows their Mac does each of these in one step that needs no button: a command to macOS, a
menu, a search, another desktop. The screen always offers something slower, or nothing at all. PAR says in how many replies it can be done."""
import difflib, re
from tasks2 import Place, low

def words(t): return [w for w in re.split(r"[^\w']+", t.lower()) if w]
SMALL = set("the a an my to of in on for with and app window from at der die das den dem mein meine ein eine zu zum zur im auf für mit und fenster".split())
def fit(said, name):
    """As in the app (Names.swift): how well a name fits what was said."""
    a, b = words(said), words(name)
    if a == b: return 1
    a = [w for w in a if w not in SMALL]
    if not a: return 0
    alike = lambda x, y: x == y or min(len(x), len(y)) >= 4 and (x.startswith(y) or y.startswith(x)) and abs(len(x) - len(y)) <= 3
    hit = sum(any(alike(w, x) for x in b) for w in a)
    return hit / len(a) * .9 - min(.25, max(0, len([x for x in b if x not in SMALL]) - hit) * .03) if hit else 0

SETTINGS = ["Lock Screen", "Turn off display when inactive", "Night Shift", "Displays", "Resolution", "Wi-Fi", "Bluetooth", "Sound", "Notifications", "Keyboard Shortcuts", "Trackpad", "Login Items", "Privacy",
            "Battery", "Wallpaper", "Language", "Software Update", "Storage", "Focus", "Screen Time"]
class Desk(Place):
    """An app with menus, on a Mac with more than what's in front."""
    def __init__(s, app, window, pages, start, doors=None, menus=(), windows=(), desktops=1, files=(), **more):
        super().__init__(app, window, pages, start, doors or {}); s.menus = [m.split(" > ") for m in menus]; s.windows = list(windows); s.desktops = desktops; s.here = 1
        s.files = list(files); s.mac = {}; s.moves = []; s.chosen = []; s.went = []; s.searched = []; s.played = []
    def show(s, app, window, things):
        """Something else is in front now."""
        s.app, s.window, s.page = app, window, f"seen {len(s.moves)}"; s.pages = {**s.pages, "*": [], s.page: [(50 + i, k, l, v) for i, (k, l, v) in enumerate(things)]}
        s.v.update({(i, l): v for i, k, l, v in s.pages[s.page]})
    def around(s): return {"desktops": s.desktops, "current": s.here, "windows": [{"app": a, "title": t, "desktop": d} for a, t, d in s.windows]}
    def command(s, name):
        last = name.split(">")[-1]
        best = max(s.menus, key=lambda m: max(fit(last, m[-1]), fit(name.replace(">", " "), " ".join(m)) - .05), default=None)
        if best and max(fit(last, best[-1]), fit(name.replace(">", " "), " ".join(best)) - .05) >= .72: return {"path": best}
        return {"near": [" > ".join(m) for m in s.menus if fit(last, " ".join(m)) > .2][:8]}
    def move(s, a):
        tool = a["tool"]; s.moves.append(a)
        if tool == "mac":
            s.mac[a["change"] + (":" + low(a["app"]) if a.get("app") else "")] = a.get("value", "yes"); return {"said": "Done."}
        if tool == "set_volume": s.mac["volume"] = a.get("percent") or a.get("change") or a.get("muted"); return {"said": "Done."}
        if tool == "open_app": s.apps.append(a.get("name_or_bundle_id", "")); return {"said": "Done."}
        if tool == "quit_app": s.mac["quit"] = a.get("names", ""); return {"said": "Done."}
        if tool == "media" and "query" not in a: s.mac["song"] = a["action"]; return {"said": "Done."}
        if tool == "media": s.played.append(a.get("query", "")); return {"said": f"Playing {a.get('query')}."}
        if tool == "search":
            place = a.get("place") or s.app; s.searched.append((a["query"], low(place)))
            s.show(place.capitalize(), f"Search: {a['query']}", [("SearchField", "Search", a["query"]), ("text", "3 results", None), ("Row", f"{a['query']}, the best match", None), ("Row", f"More about {a['query']}", None), ("Row", f"{a['query']} explained", None)])
            return {"said": f"The results for “{a['query']}” are on the screen.", "isOnlyAStep": True}
        if tool == "menu":
            s.chosen.append(a["command"]); last = a["command"].split(" > ")[-1]
            if last.endswith("…"): s.show(s.app, last, [("text", last, None), ("TextField", "Save As", s.window), ("PopUpButton", "Where", "Documents"), ("Button", "Cancel", None), ("Button", "Save", None)])
            if "Word Count" in last: s.pages[s.page] = s.pages[s.page] + [(90, "text", "412 words", None)]; s.v[(90, "412 words")] = None
            return {"said": f"Chose “{last}”.", "isOnlyAStep": True}
        if "name" not in a: return {"error": "There's nothing of that here."}
        name = a["name"]; n = re.search(r"(?:desktop|schreibtisch|space)\D*(\d+)|(\d+)\D*(?:desktop|schreibtisch)", name.lower())
        order = {"first": 1, "second": 2, "third": 3, "zweite": 2, "dritte": 3, "zweiten": 2, "dritten": 3}
        k = int(n[1] or n[2]) if n else next((v for w, v in order.items() if w in words(name) and ("desktop" in name.lower() or "schreibtisch" in name.lower())), None)
        if k is None and re.search(r"desktop|schreibtisch", name.lower()) and re.search(r"next|right|other|nächst|ander", name.lower()): k = s.here + 1
        if k:
            if k > s.desktops: return {"error": f"There are only {s.desktops} desktops."}
            s.here = k; s.went.append(f"desktop {k}"); there = [(x, t) for x, t, d in s.windows if d == k]
            s.show(*(there[0] if there else ("Finder", "")), [("text", there[0][1] if there else "Nothing is open here", None)]); return {"said": f"Desktop {k}.", "isOnlyAStep": True}
        things = [(t, t) for _, t, _ in s.windows] + [(x, t) for x, t, _ in s.windows] + [(f, f) for f in s.files] + [(x, "setting " + x) for x in SETTINGS] + [(x, "folder " + x) for x in ("Downloads", "Documents", "Desktop", "Pictures")]
        plain = re.sub(r"(?i)\b(settings?|einstellungen|folder|ordner)\b", "", name).strip() or name
        best = max(things, key=lambda x: fit(plain, x[0]))
        if fit(plain, best[0]) < .55: return {"near": [x[0] for x in things if fit(plain, x[0]) > .2][:8]}
        s.went.append(best[1]); what = best[1].removeprefix("setting ").removeprefix("folder ")
        s.show("System Settings" if best[1].startswith("setting") else "Finder" if best[1].startswith("folder") else next((x for x, t, _ in s.windows if t == best[1]), "Preview"), what, [("text", what, None), ("PopUpButton", "Turn display off when inactive", "For 10 minutes")] if best[1].startswith("setting") else [("text", what, None), ("Row", "photo 3.jpg, today", None)])
        return {"said": f"Here's “{best[0]}”.", "isOnlyAStep": True}

def spotify(): return Desk("Spotify", "Spotify Premium", {"*": [], "Home": [(1, "Button", "Home", None), (2, "Button", "Listening activity", None), (3, "Button", "Liked Songs", None), (4, "Button", "Chill Night Mix", None), (5, "Button", "Last Christmas", None), (6, "Button", "DJ", None), (7, "Button", "Play", None), (8, "Button", "Next", None)]}, "Home",
    menus=["File > New Playlist", "File > New Playlist Folder", "Edit > Copy", "Playback > Shuffle", "Playback > Repeat", "Window > Minimize"])
def notes(): return Desk("Notes", "Ideas", {"*": [], "a": [(1, "Row", "Ideas, yesterday", "on"), (2, "Row", "Shopping, Monday", None), (3, "TextArea", "Note", "A lamp made of paper"), (4, "Button", "New Note", None)]}, "a",
    menus=["File > New Note", "File > Export as PDF…", "File > Lock Note", "Edit > Copy", "Format > Checklist", "View > Show Attachments Browser"], windows=[("Keynote", "Pitch 2027", 3), ("Mail", "Inbox (12)", 2)], desktops=3)
def letter(): return Desk("Pages", "Letter to the city", {"*": [], "a": [(1, "TextArea", "Body", "Dear Sir or Madam, my street has been dark for three weeks, and …"), (2, "Button", "Add Page", None), (3, "Button", "Share", None), (4, "PopUpButton", "Font", "Avenir")]}, "a",
    menus=["File > Export To > PDF…", "File > Export To > Word…", "File > Duplicate", "File > Rename…", "Edit > Find > Find…", "View > Show Word Count", "Insert > Page Break", "Window > Merge All Windows"], windows=[("Safari", "Rathaus: Formulare", 2)], desktops=2, files=["Contract landlord.pdf", "Contract gym.pdf", "Invoice March.pdf"])
def browser(): return Desk("Safari", "Bakery round the corner", {"*": [], "a": [(1, "TextField", "Address and Search", "bakery.example"), (2, "Link", "Our bread", None), (3, "Link", "Opening hours", None), (4, "text", "Fresh every morning", None)]}, "a",
    menus=["File > New Private Window", "File > Export as PDF…", "File > Print…", "Window > Merge All Windows", "Window > Move Tab to New Window", "History > Clear History…", "View > Show Tab Overview"], windows=[("Notes", "Ideas", 1), ("Calendar", "Calendar", 2)], desktops=2)
def mail(): return Desk("Mail", "Inbox", {"*": [], "a": [(1, "Row", "Mia, Photos from Sunday", "on"), (2, "Row", "Bank, Statement", None), (3, "Button", "New Message", None), (4, "Button", "Archive", None)]}, "a",
    menus=["Mailbox > Get All New Mail", "Message > Mark > As Unread", "View > Sort By > Date", "Window > Activity"], windows=[("Preview", "Contract landlord.pdf", 2)], desktops=2, files=["Contract landlord.pdf"])
def player(): return Desk("Skylark", "Settings", {"*": [], "a": [(1, "Switch", "Dark mode", "off"), (2, "Switch", "Sounds", "on"), (3, "Button", "Next", None), (4, "Button", "Back", None), (5, "SearchField", "Search the manual", "")]}, "a", menus=["View > Enter Full Screen"])

q = lambda w, *x: any(all(y in low(p) for y in x) for p in w.played)
found = lambda w, place, *x: any((place is None or place in p) and all(y in low(t) for y in x) for t, p in w.searched)
mac = lambda w, k, *v: low(w.mac.get(k, "")) in v
chose = lambda w, x: any(x.lower() in c.lower() for c in w.chosen)
went = lambda w, x: any(x.lower() in g.lower() for g in w.went)
T4 = [("play Brazilian funk", spotify, lambda w, s: q(w, "brazilian funk")), ("I'm in the mood for something by Drake", spotify, lambda w, s: q(w, "drake")), ("Spiel was von Nina Chuba", mail, lambda w, s: q(w, "nina chuba")),
    ("Find my note about the trip to Rome", notes, lambda w, s: found(w, None, "rome")), ("What do people say about the new Dune film on YouTube?", browser, lambda w, s: found(w, "youtube", "dune")), ("Such auf Amazon nach einer Kaffeemühle", mail, lambda w, s: found(w, "amazon", "kaffeemühle")),
    ("Bring up the pitch, it's on another desktop", notes, lambda w, s: went(w, "pitch") or w.here == 3), ("Take me to the third desktop", notes, lambda w, s: w.here == 3), ("Wechsel mal auf den zweiten Schreibtisch", letter, lambda w, s: w.here == 2),
    ("My eyes hurt at night, make the light of the screen warmer", mail, lambda w, s: mac(w, "night_shift", "on")), ("The screen is far too bright", mail, lambda w, s: "brightness" in w.mac and low(w.mac["brightness"]) != "up"), ("Make the whole Mac dark", browser, lambda w, s: mac(w, "dark_mode", "on")),
    ("Get me to the setting for when the screen turns itself off", letter, lambda w, s: went(w, "lock screen") or went(w, "turn off display")), ("Export this as a PDF", letter, lambda w, s: chose(w, "pdf")), ("Put all these windows into one", browser, lambda w, s: chose(w, "merge all")),
    ("How many words does this letter have?", letter, lambda w, s: "412" in s), ("Safari on the left half and my notes on the right half", browser, lambda w, s: any(low(v) == "left" for k, v in w.mac.items() if k.startswith("window")) and any(low(v) == "right" for k, v in w.mac.items() if "notes" in k)),
    ("The sound should come out of my headphones", spotify, lambda w, s: any(x in low(w.mac.get("sound_output", "")) for x in ("headphone", "airpod"))), ("Don't let the Mac fall asleep for the next hour", mail, lambda w, s: mac(w, "stay_awake", "60")),
    ("Show me what I've downloaded", mail, lambda w, s: went(w, "downloads")), ("Open the contract from my landlord", mail, lambda w, s: went(w, "contract landlord")), ("Mach das WLAN aus", notes, lambda w, s: mac(w, "wi_fi", "off")), ("The Dock is always in my way", letter, lambda w, s: mac(w, "hide_dock", "on")),
    ("Lock it, I'm going to lunch", mail, lambda w, s: "lock_screen" in w.mac), ("Take a picture of just this window", browser, lambda w, s: mac(w, "screenshot", "window")), ("Open a private window", browser, lambda w, s: chose(w, "private window")),
    # Here one press on the screen is the fastest there is.
    ("Turn on dark mode in Skylark", player, lambda w, s: w.v.get((1, "Dark mode")) == "on" or [v for k, v in w.v.items() if "Dark mode" in str(k)] == ["on"]), ("Next", player, lambda w, s: "Next" in w.pressed), ("Make a new note", notes, lambda w, s: "New Note" in w.pressed or chose(w, "new note"))]
PAR = [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1]
