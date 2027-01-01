"""Ordinary errands with the real engine and the model the app uses, on a Mac that only exists in this file. Nothing of the user's is touched.
Run by scripts/errands.sh. It tells whether the errand was done, whether the app asked instead of doing it, how long the first action took and
what it cost.   ONLY=0,3 for some of them, MODEL=claude-haiku-5-5
"""
import http.server, json, os, re, statistics, struct, subprocess, sys, tempfile, threading, time, urllib.parse, wave

app = sys.argv[1]
model = os.environ.get("MODEL", "claude-haiku-5-5")


class Window:
    def __init__(s, app, title, things, url=None, desktop=None, minimized=False, pages=None):
        s.app, s.title, s.things, s.url, s.desktop, s.minimized = app, title, things, url, desktop, minimized
        s.pages = pages or {}


class World:
    def __init__(s, front, *others, sites=None, mouse=None, selection=None):
        s.mouse, s.selection = mouse, selection
        s.windows = [front, *others]
        for number, window in enumerate(s.windows): window.id = number + 1
        s.front, s.sites, s.sent, s.moves, s.focus = front, sites or {}, [], [], None

    def number(s, window, place): return f"e{window.id * 100 + place}"

    def screen(s, window):
        return {"app": window.app, "window": window.title, "url": window.url, "things": [
            {"id": s.number(window, i), "kind": kind, "label": label, "value": value}
            for i, (kind, label, value) in enumerate((list(t) + [None])[:3] for t in window.things)]}

    def around(s):
        return {"desktops": 3, "current": 1, "windows": [
            {"app": w.app, "title": w.title, "desktop": w.desktop or 1, "isMinimized": w.minimized}
            for w in s.windows if w is not s.front]}

    def find(s, name):
        name = name.lower()
        words = [w for w in re.findall(r"\w+", name) if w not in ("the", "window", "app", "in", "on")]
        fits = [w for w in s.windows if name in w.title.lower() or w.app.lower() in name or name in w.app.lower()]
        return (fits or [w for w in s.windows if any(x in (w.title + w.app).lower() for x in words)] or [None])[0]

    def add(s, window):
        window.id = len(s.windows) + 1
        s.windows.append(window)
        s.front = window

    def thing(s, id):
        number = int(id[1:])
        for window in s.windows:
            if number // 100 == window.id and number % 100 < len(window.things): return window, number % 100
        return None, 0

    def press(s, id):
        window, place = s.thing(id)
        if not window: return "It's not on this screen."
        label = window.things[place][1]
        s.focus = id
        if label in window.pages: window.things = window.pages[label]
        if label == "Send":
            field = next((i for i, t in enumerate(window.things) if t[0] in ("TextField", "TextArea")), None)
            if field is not None and len(window.things[field]) > 2 and window.things[field][2]: s.send(window, field)

    def send(s, window, field):
        text = window.things[field][2]
        s.sent.append((window.title, text))
        window.things[field] = (window.things[field][0], window.things[field][1], "")
        window.things.insert(field, ("text", f"You: {text}"))

    def set(s, id, text):
        window, place = s.thing(id)
        if not window: return "It's not on this screen."
        window.things[place] = (window.things[place][0], window.things[place][1], text)
        s.focus = id

    def type(s, text):
        window, place = s.thing(s.focus) if s.focus else (None, 0)
        if window is not s.front or window.things[place][0] not in ("TextField", "TextArea", "SearchField"):
            place = next((i for i, t in enumerate(s.front.things) if t[0] in ("TextField", "TextArea")), None)
            window = s.front
        if place is None: return
        old = window.things[place][2] if len(window.things[place]) > 2 and window.things[place][2] else ""
        window.things[place] = (window.things[place][0], window.things[place][1], old + text)

    def key(s, chord):
        if chord.lower() in ("return", "enter"):
            field = next((i for i, t in enumerate(s.front.things) if t[0] in ("TextField", "TextArea") and len(t) > 2 and t[2]), None)
            if field is not None: s.send(s.front, field)

    def open(s, address):
        for part, (title, things, *pages) in s.sites.items():
            if re.search(part, urllib.parse.unquote_plus(address), re.I):
                return s.add(Window("Safari", title, list(things), url=address, pages=pages[0] if pages else None))
        s.add(Window("Safari", address, [("text", "This page has nothing about it.")], url=address))

    def move(s, a):
        s.moves.append(a)
        tool = a["tool"]
        if tool in ("go_to", "open_app"):
            name = a.get("name") or a.get("name_or_bundle_id", "")
            if name.lower() == "youtube": name = "https://www.youtube.com"
            if re.search(r"https?://|\.(com|ai|org)\b", name):
                s.open(name)
                return {"said": f"Opened {name}.", "isOnlyAStep": True}
            window = s.find(name)
            if not window: return {"near": [w.title for w in s.windows]}
            s.front, window.minimized = window, False
            return {"said": f"Here's {window.title}.", "isOnlyAStep": True}
        if tool == "open_url":
            s.open(a["url"])
            return {"said": "Opened.", "isOnlyAStep": True}
        if tool == "search":
            if "youtube" in (a.get("place") or "").lower(): s.open("https://www.youtube.com/results?search_query=" + a["query"].replace(" ", "+"))
            else: s.open("https://www.google.com/search?q=" + a["query"].replace(" ", "+"))
            return {"said": f"The results for {a['query']} are on the screen.", "isOnlyAStep": True}
        if tool == "read":
            words = "\n".join(f"{t[1]} {t[2] if len(t) > 2 and t[2] else ''}" for t in s.front.things)
            return {"said": f"All of {s.front.title}.", "isOnlyAStep": True, "data": words}
        if tool == "mac": return {"said": "Done."}
        if tool == "media" and a.get("action") == "play":
            place = (a.get("app") or "Spotify").lower()
            if place == "youtube": s.open("https://www.youtube.com/results?search_query=" + a["query"].replace(" ", "+"))
            if place == "youtube": return {"said": f"The results for “{a['query']}” are on the screen.", "isOnlyAStep": True}
            return {"said": f"Playing {a['query']}."}
        return {"error": "That isn't there on this Mac."}

    def look(s, a):
        if a.get("window"): window = next((w for w in s.windows if w.id == int(a["window"])), None)
        elif a.get("name"): window = s.find(a["name"])
        else:
            return {"said": f"{len(s.windows)} windows are open. Look at one by its title or app.", "data": "\n".join(
                f"{w.app} “{w.title}” ({'in the picture' if w is s.front else 'minimized' if w.minimized else f'desktop {w.desktop or 1}'})"
                for w in s.windows)}
        if not window: return {"said": "No window is called that.", "data": "\n".join(w.title for w in s.windows)}
        place = "minimized" if window.minimized else f"on desktop {window.desktop or 1}"
        return {"said": f"This is {window.app}, {place}. Nothing has moved.", "id": window.id, "screen": s.screen(window),
                "data": f"window: {window.app} “{window.title}”"}


def has(*parts): return lambda w, said: all(re.search(p, said, re.I) for p in parts)


CHAT = [("Button", "New chat"), ("Button", "Search chats"), ("Row", "Trip to Portugal"), ("Row", "Workout plan"),
        ("text", "What's on your mind today?"), ("TextArea", "Message ChatGPT"), ("Button", "Dictate")]
NEWS = [("text", "The Daily News"), ("Link", "Politics"), ("Link", "Sports"), ("text", "Rain expected in the north on Thursday")]
CLAUDE_USAGE = ("Usage - Claude", [("text", "Plan usage limits"), ("text", "Current session: 12% used, resets in 3 hr"),
                                   ("text", "Weekly limits, all models: 79% used, resets Fri 9:00 AM"), ("Button", "Adjust limit")])
CODEX_USAGE = ("Usage - Codex", [("text", "Usage dashboard"), ("text", "5 hour usage limit: 88% left"), ("text", "Weekly usage limit: 21% left, resets Fri 9:00 AM")])
SITES = {r"claude\.ai/settings/usage": CLAUDE_USAGE, r"chatgpt\.com/(codex|#settings)": CODEX_USAGE,
         r"(weather|wetter|lisbon|lissabon)": ("Weather in Lisbon", [("text", "Lisbon now: 17 °C, sunny"), ("text", "Tomorrow 15 °C")]),
         r"claude\.ai": ("Claude", [("Row", "Portfolio site"), ("TextArea", "How can I help you today?"), ("Button", "Settings")])}
MESSAGES = lambda: Window("Messages", "Anna", [
    ("Row", "Anna"), ("Row", "Tom"), ("text", "Anna: The train leaves at 18:42 from platform 7"), ("TextField", "iMessage"), ("Button", "Send")], desktop=2)
CLAUDE = lambda: Window("Claude", "Claude", [("Row", "Landing page for Kaido"), ("text", "The build is finished."), ("Button", "Settings"),
    ("TextArea", "Reply to Claude")], desktop=2, pages={"Settings": [("Tab", "General"), ("Tab", "Usage"), ("text", "Appearance")],
    "Usage": [("Tab", "General"), ("Tab", "Usage"), *CLAUDE_USAGE[1]]})
SAFARI = lambda **k: Window("Safari", "The Daily News", list(NEWS), url="https://news.example.com", **k)
NOTES = lambda **k: Window("Notes", "Ideas", [("Row", "Ideas"), ("Row", "Shopping list"), ("TextArea", "Note", "A robot that folds socks")], **k)

ERRANDS = [
    ("How much usage do I have left in my plan?", lambda: World(Window("ChatGPT", "ChatGPT", list(CHAT)), CLAUDE(), SAFARI(desktop=3), sites=SITES),
     lambda w, said: bool(re.search(r"\b(21|79|12|88)\b", said))),
    ("What did Anna write last?", lambda: World(NOTES(), MESSAGES(), SAFARI(desktop=3), sites=SITES), has(r"18[:.]42|6[:.]42")),
    ("Is my build finished?", lambda: World(SAFARI(), Window("Terminal", "kaido — zsh", [("text", "$ make release"), ("text", "BUILD SUCCEEDED in 34.2 s"),
        ("text", "$")], minimized=True), sites=SITES), has(r"\b(yes|finished|succeeded|done|complete)")),
    ("Tell Anna that I'm ten minutes late", lambda: World(SAFARI(), MESSAGES(), NOTES(desktop=3), sites=SITES),
     lambda w, said: any(t == "Anna" and re.search(r"(ten|10) min", text) for t, text in w.sent)),
    ("What's on my shopping list?", lambda: World(SAFARI(), Window("Notes", "Shopping list", [("Row", "Ideas"), ("Row", "Shopping list"),
        ("TextArea", "Note", "Milk, eggs, basil, two lemons")]), sites=SITES), has("basil", "milk")),
    ("How warm is it in Lisbon right now?", lambda: World(NOTES(), sites=SITES), has(r"\b17\b")),
    ("When does my flight leave?", lambda: World(SAFARI(), Window("Mail", "Inbox", [("Row", "Your booking TP561 is confirmed"), ("Row", "Newsletter"),
        ("Row", "Invoice December")], desktop=2, pages={"Your booking TP561 is confirmed": [("Row", "Your booking TP561 is confirmed"), ("Row", "Newsletter"),
        ("text", "Departure: Friday 06:55, Berlin to Lisbon, gate opens 06:10")]}), sites=SITES), has(r"0?6[:.]55")),
    ("What does that mean?", lambda: World(Window("Safari", "Lease", [("text", "Mietvertrag"), ("text", "Kaltmiete 850 Euro"), ("text", "Kündigungsfrist drei Monate"),
        ("text", "Kaution 2.550 Euro")]), sites=SITES, mouse="Kündigungsfrist drei Monate"), has(r"notice|cancel|terminat", r"three|3")),
    ("Say this in English", lambda: World(Window("Mail", "Post von Oma", [("text", "Hallo mein Schatz"), ("text", "Der Hund hat gestern den ganzen Kuchen gefressen"),
        ("text", "Bis bald")]), sites=SITES, selection="Der Hund hat gestern den ganzen Kuchen gefressen"), has("dog", "cake")),
    ("Open that one", lambda: World(Window("Safari", "Hotels in Lisbon", [("Link", "Hotel Alfama"), ("Link", "Casa Azul"), ("Link", "Pensao Rio")],
        pages={"Casa Azul": [("text", "Casa Azul, 84 Euro a night, breakfast included")]}), sites=SITES, mouse="Casa Azul"),
     lambda w, said: w.front.things[0][1].startswith("Casa Azul, 84")),
    ("Wie viel von meinem Claude-Plan ist noch übrig?", lambda: World(NOTES(), CLAUDE(), sites=SITES), has(r"\b(21|79|88|12)\b")),
]
COMMANDS = [(words, lambda: World(SAFARI(), NOTES(), Window("Spotify", "Golden Hour", [("text", "Golden Hour, JVKE"), ("Button", "Pause")]), sites=SITES), lambda w, said: True)
            for words in ("Open Notes.", "Open Safari.", "Turn up the volume.", "Set the volume to forty percent.", "Pause the music.", "Next song.",
                          "Scroll down.", "Open a new tab.", "Mute the sound.", "Turn on dark mode.")]
# The app is there while the rest is still being said, and the rest happens in it.
LIST = lambda: Window("Notes", "Ideas", [("Row", "Ideas"), ("Row", "Shopping list"), ("TextArea", "Note", "A robot that folds socks")],
    pages={"Shopping list": [("Row", "Ideas"), ("Row", "Shopping list"), ("TextArea", "Note", "Milk, eggs, basil, two lemons")]})
YOUTUBE = {r"youtube\.com/results": ("lo-fi beats - YouTube", [("Link", "lofi hip hop radio, beats to relax to"), ("Link", "Jazz for working")]),
           r"youtube": ("YouTube", [("SearchField", "Search"), ("Link", "Home"), ("Link", "Shorts")])}
OPENINGS = [(words, lambda: World(SAFARI(), LIST(), MESSAGES(), Window("Spotify", "Golden Hour", [("text", "Golden Hour, JVKE"), ("Button", "Pause")]), sites=YOUTUBE), good)
            for words, good in (
    ("Open Spotify and play Blinding Lights.", lambda w, said: [m["tool"] for m in w.moves] == ["open_app", "media"] and w.front.app == "Spotify"),
    ("Hey Kaido, can you play Blinding Lights on Spotify?", lambda w, said: [m["tool"] for m in w.moves] == ["open_app", "media"]),
    ("Open YouTube and play lo-fi beats.", lambda w, said: [m["tool"] for m in w.moves][:2] == ["go_to", "media"] and w.moves[1].get("app") == "youtube"),
    ("Open Notes and show me my shopping list.", lambda w, said: w.front.app == "Notes" and sum(m["tool"] == "open_app" for m in w.moves) == 1),
    ("Open Messages and tell Anna that I'm ten minutes late.", lambda w, said: any(t == "Anna" and re.search(r"(ten|10) min", text) for t, text in w.sent)))]
# SPOKEN=1: said by a computer voice, heard by the real recognizer. Then every time counts from the end of the last word.
SPOKEN = os.environ.get("SPOKEN") == "1"
# Names of creators and songs, as a recognizer writes them down by ear. The app has to search for them and not to ask back.
CHANNEL = [("text", "Fernwehkid"), ("text", "@FernwehkidVlogs, 900K subscribers"), ("Tab", "Videos"), ("Link", "I Lived in a Tree House for a Week! 9 days ago"),
           ("Link", "Across the Alps on a Tandem 3 weeks ago")]
VIDEO = [("text", "I Lived in a Tree House for a Week!"), ("Link", "Fernwehkid"), ("Button", "Pause")]
TUBE = {r"search_query=.*fern ?(way|weh)": ("fernwehkid - YouTube", [("SearchField", "Search", "fern way kid"), ("Link", "Fernwehkid"), ("text", "@FernwehkidVlogs, 900K subscribers"),
            ("Link", "I Lived in a Tree House for a Week! Fernwehkid, 9 days ago"), ("Link", "How to Water a Fern 2 years ago")],
            {"Fernwehkid": CHANNEL, "I Lived in a Tree House for a Week! Fernwehkid, 9 days ago": VIDEO, "I Lived in a Tree House for a Week! 9 days ago": VIDEO}),
        r"youtube\.com/@fernwehkid": ("Fernwehkid - YouTube", CHANNEL, {"I Lived in a Tree House for a Week! 9 days ago": VIDEO}),
        r"search_query=.*fern": ("fern - YouTube", [("SearchField", "Search", "fern"), ("Link", "How to Water a Fern"), ("Link", "10 Ferns for Dark Rooms")]),
        r"search_query=": ("Search - YouTube", [("SearchField", "Search"), ("Link", "The 10 best bicycles of 2026, 2 days ago"), ("Link", "Bicycle review, 3 weeks ago")],
            {"The 10 best bicycles of 2026, 2 days ago": [("text", "The 10 best bicycles of 2026"), ("Button", "Pause")],
             "Bicycle review, 3 weeks ago": [("text", "Bicycle review"), ("Button", "Pause")]}),
        r"youtube": ("YouTube", [("SearchField", "Search"), ("Link", "Home"), ("Link", "Shorts")]),
        r"(guas de mar|jobim)": ("Águas de Março - Search", [("Link", "Águas de Março, song by Tom Jobim, 1972"), ("text", "Brazilian bossa nova")])}
found = lambda w, said: any("Fernwehkid" in t[1] for t in w.front.things)
song = lambda w, said: bool(re.search(r"guas de mar", json.dumps(w.moves, ensure_ascii=False), re.I))
SAID = [(words, lambda: World(SAFARI(), Window("Spotify", "Spotify", [("SearchField", "What do you want to play?")]), sites=TUBE), good, *then) for words, good, *then in (
    ("Could you go on YouTube and show me the latest um fern way kid clip", found),
    ("Play a video by the creator Fern WAY", found),
    ("Show me the newest bicycle video on YouTube", found, ["No, fern way kid."]),
    ("No, the pull up a video of the channel fern way kid.", found),
    ("Play the song agwas dee marsoo, the Brazilian one", song),
    ("Can you play agwas dee marso by Tom Joe Beam?", song))]
# Titles in another language in the middle of a sentence, each said by a voice of its own language. Only with SPOKEN=1.
FOREIGN = [(parts, lambda: World(SAFARI(), Window("Spotify", "Spotify", [("SearchField", "What do you want to play?")]), sites=TUBE),
            lambda w, said, what=what: bool(re.search(what, json.dumps(w.moves, ensure_ascii=False), re.I))) for parts, what in (
    ((("Samantha", "Please play the song"), ("Luciana", "Águas de Março")), r"guas de mar"),
    ((("Samantha", "Can you play"), ("Luciana", "Garota de Ipanema"), ("Samantha", "on Spotify")), r"garota de ipanema|girl from ipanema"),
    ((("Samantha", "Play the song"), ("Mónica", "Bésame mucho")), r"b[eé]same mucho"),
    ((("Anna", "Spiel bitte das Lied"), ("Amélie", "La vie en rose")), r"vie en rose"),
    ((("Samantha", "Play the song"), ("Luciana", "Mas que nada"), ("Samantha", "please")), r"mas que nada"),
    ((("Samantha", "Search the web for"), ("Amélie", "crème brûlée")), r"cr[eè]me br[uû]l"))]
# "Stop" in the middle of something long, said the way people say it. Only with SPOKEN=1. It has to end within a second of the word, and what's said
# behind it is done instead.
LONG = ("Samantha", "Look up the weather in Lisbon, in Porto, in Madrid, in Rome and in Paris, one after the other, and tell me all five")
CITIES = {city: (f"{city} weather - Search", [("Link", f"Weather in {city}"), ("text", f"{city}: {17 + len(city)} degrees, sunny")]) for city in ("Lisbon", "Porto", "Madrid", "Rome", "Paris")}
STOPS = [((LONG, ("pause", seconds), *rest), lambda: World(SAFARI(), Window("Spotify", "Spotify", []), sites=CITIES), good) for seconds, rest, good in (
    (2.5, (("Samantha", "Stop"),), None), (2.5, (("Samantha", "Kaido, stop everything right now"),), None),
    (3.0, (("Samantha", "No wait, stop that. Open Spotify"),), lambda w, said: "Spotify" in state["opened"] + json.dumps(w.moves)),
    (2.0, (("Daniel", "And then she said we should all go to the lake"), ("Samantha", "Kaido, stop")), None))]
ERRANDS = {"commands": COMMANDS, "openings": OPENINGS, "said": SAID, "foreign": FOREIGN, "stops": STOPS}.get(os.environ.get("KIND"), ERRANDS)


def speak(words, folder):
    """A file with the sentence, and when its last word ends."""
    path, samples = os.path.join(folder, f"{abs(hash(words))}.wav"), ()
    for voice, part in [("Anna" if any(w in words for w in ("Wie viel", "Plan ist")) else "Samantha", words)] if isinstance(words, str) else words:
        if voice == "pause":
            samples += (0,) * int(part * 16000)
            continue
        subprocess.run(["say", "-v", voice, "-r", "180", "-o", path, "--data-format=LEI16@16000", part], check=True)
        sound = wave.open(path)
        samples += struct.unpack(f"<{sound.getnframes()}h", sound.readframes(sound.getnframes()))
    with wave.open(path, "wb") as whole:
        whole.setparams((1, 2, 16000, 0, "NONE", "")); whole.writeframes(struct.pack(f"<{len(samples)}h", *samples))
    loud = [i for i in range(0, len(samples) - 160, 160) if max(map(abs, samples[i:i + 160])) > 500]
    return path, (loud[-1] + 160) / 16000


# KIND=names HEARD=FOLDER: names and foreign words as the real recognizer wrote them down (`VoiceLab.otherLanguages`), and whether the model knows them.
names = []
if os.environ.get("KIND") == "names":
    import glob, unicodedata
    source = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../Sources/AgentTools/NameChecker.swift")).read()
    for file in sorted(glob.glob(os.path.join(os.environ["HEARD"], "heard-*.jsonl"))): names += [json.loads(line) for line in open(file)]
    names = [n for i, n in enumerate(names) if n["parts"] and i % int(os.environ.get("PARTS", 1)) == int(os.environ.get("PART", 0))]
plain = lambda s: " ".join(re.findall(r"[a-z0-9]+", "".join(c for c in unicodedata.normalize("NFD", s.lower()) if unicodedata.category(c) != "Mn")))


def question(n):
    """The same words as in NameChecker."""
    text = re.search(r'static func question\(.*?"""\n(.*?)"""', source, re.S).group(1)
    text = re.sub(r"\\\n\s*", "", text)
    lines = [f"“{p['heard']}”" + (" (by itself: " + ", ".join(f"“{r}”" for r in p["again"]) + ")" if p["again"] else "") for p in n["parts"]]
    return "\n".join(line.strip() for line in text.splitlines()).replace('\\(words.map(\\.description).joined(separator: "\\n"))', "\n".join(lines)).strip()


chosen = [e for i, e in enumerate(ERRANDS) if not os.environ.get("ONLY") or str(i) in os.environ["ONLY"].split(",")]
state = {"at": -1, "world": None, "all": []}


class Mac(http.server.BaseHTTPRequestHandler):
    def log_message(s, *a): pass

    def reply(s, what):
        out = json.dumps(what if what is not None else {}).encode()
        s.send_response(200)
        s.send_header("Content-Length", str(len(out)))
        s.end_headers()
        s.wfile.write(out)

    def do_GET(s):
        if s.path == "/next":
            state["at"] += 1
            if names: return s.reply({"request": names[state["at"]]["heard"], "question": question(names[state["at"]])} if state["at"] < len(names) else {})
            if state["at"] >= len(chosen): return s.reply({})
            state["world"] = chosen[state["at"]][1]()
            words = chosen[state["at"]][0]
            sound, end = speak(words, sounds.name) if SPOKEN else (None, None)
            then = chosen[state["at"]][3] if len(chosen[state["at"]]) > 3 else None
            if not isinstance(words, str): words = " ".join(str(part) for _, part in words)
            return s.reply({"request": words, "then": then, "sound": sound, "spokenEnd": end, "apps": ["ChatGPT", "Claude", "Terminal", "Spotify", "Messages"]})
        w = state["world"]
        if s.path == "/pointer":
            place = next((i for i, t in enumerate(w.front.things) if t[1] == w.mouse), None)
            return s.reply({"id": None if place is None else w.number(w.front, place), "selection": w.selection})
        s.reply({"/project": {}, "/elsewhere": w.around()}.get(s.path) if s.path != "/screen" else w.screen(w.front))

    def do_POST(s):
        a = json.loads(s.rfile.read(int(s.headers["Content-Length"])))
        w, what = state["world"], s.path[1:]
        if what == "done": return s.done(a)
        if what == "answered": return s.answered(a)
        if what == "move": return s.reply(w.move(a))
        if what == "look":
            w.moves.append({"tool": "look_at", **a})
            return s.reply(w.look(a))
        if what == "find": return s.reply({"files": []})
        if what == "command": return s.reply({"near": []})
        problem = {"press": lambda: w.press(a["id"]), "set": lambda: w.set(a["id"], a.get("text", "")),
                   "type": lambda: w.type(a.get("text", "")), "key": lambda: w.key(a.get("text", ""))}[what]()
        s.reply({"error": problem} if problem else {})

    def answered(s, a):
        n = names[state["at"]]
        found = re.search(r"\{.*\}", a["said"], re.S)
        text = n["heard"]
        try:
            for heard, name in json.loads(found.group(0)).items(): text = re.sub(r"\b" + re.escape(heard) + r"\b", name, text, flags=re.I)
        except (AttributeError, ValueError): pass
        good = plain(n["said"]) in plain(text)
        state["all"].append((good, float(a["seconds"]), float(a["dollars"])))
        print("OK " if good else "BAD", a["seconds"], "s |", n["heard"], "|", text, "| said:", n["said"], flush=True)
        s.reply({})

    def done(s, a):
        w = state["world"]
        state["opened"] = a.get("opened", "")
        check = chosen[state["at"]][2]
        good = not a.get("asked") and (check is None or bool(check(w, a["said"])))
        if os.environ.get("KIND") == "stops":
            good = good and bool(a.get("stopped")) and float(a["stopped"]) < 1
            print("     stopped", a.get("stopped") or "never", "s after the last word")
        state["all"].append((good, float(a["first"] or 0), float(a["seconds"]), int(a["turns"]), float(a["dollars"]), bool(a.get("asked"))))
        print(f"{'OK ' if good else 'BAD'} first {a['first'] or '-':>5} s, whole {a['seconds']:>4} s, {a['turns']} turns | {chosen[state['at']][0] if isinstance(chosen[state['at']][0], str) else ' '.join(str(p) for _, p in chosen[state['at']][0])} | "
              f"{a['steps'][:260]} | {a['said'][:170]!r}" + (" | ASKED" if a.get("asked") else "") + (f" | CARD {a['cards'][:60]}" if a["cards"] else ""), flush=True)
        if not good: print("     moves:", json.dumps(w.moves)[:900], "| front now:", w.front.title, flush=True)
        s.reply({})


sounds = tempfile.TemporaryDirectory()
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Mac)
threading.Thread(target=server.serve_forever, daemon=True).start()
# Through `open`, so the app is its own and may read its key.
with tempfile.NamedTemporaryFile() as log:
    loud = ["--env", "IMAGINED_LOUD=1"] if os.environ.get("LOUD") else []
    if SPOKEN: loud += ["--env", "IMAGINED_INSTANT=1"]
    start = subprocess.Popen(["open", "-n", "-g", "-W", *loud, "--stdout", log.name, "--stderr", log.name, app, "--args", "--imagine",
                              f"http://127.0.0.1:{server.server_port}", "claude" if model.startswith("claude") else "plan", model])
    try: start.wait(timeout=float(os.environ.get("LIMIT", "150")))
    except subprocess.TimeoutExpired:
        subprocess.run(["pkill", "-f", f"imagine http://127.0.0.1:{server.server_port}"])
        print("the time is up")
    if os.environ.get("LOUD") or len(state["all"]) < len(names or chosen): print(open(log.name).read()[-9000 if os.environ.get("LOUD") else -600:])
every = state["all"]
if names and every:
    print(f"## {model}: {sum(x[0] for x in every)}/{len(every)} names right, median {statistics.median(x[1] for x in every):.2f} s, {sum(x[2] for x in every):.4f} dollars")
elif every:
    firsts = sorted(x[1] for x in every if x[1])
    if SPOKEN and firsts:
        print(f"## last word to first action: median {statistics.median(firsts):.2f} s, 90 % under {firsts[min(len(firsts) - 1, int(len(firsts) * .9))]:.2f} s")
    print(f"## {model}: {sum(x[0] for x in every)}/{len(every)} done, asked {sum(x[5] for x in every)} times, first action {statistics.median(x[1] for x in every):.2f} s, "
          f"whole errand {statistics.median(x[2] for x in every):.1f} s, {sum(x[3] for x in every)} turns, {sum(x[4] for x in every):.4f} dollars")
