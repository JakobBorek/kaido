"""Ordinary errands with the real engine and the model the app uses, on a Mac that only exists in this file. Nothing of the user's is touched.
Run by scripts/errands.sh. It tells whether the errand was done, whether the app asked instead of doing it, how long the first action took and
what it cost.   ONLY=0,3 for some of them, MODEL=claude-haiku-5-5
"""
import http.server, json, os, re, statistics, struct, subprocess, sys, tempfile, threading, time, wave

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
        for part, (title, things) in s.sites.items():
            if re.search(part, address): return s.add(Window("Safari", title, list(things), url=address))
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
            s.open("https://www.google.com/search?q=" + a["query"].replace(" ", "+"))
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
ERRANDS = {"commands": COMMANDS, "openings": OPENINGS}.get(os.environ.get("KIND"), ERRANDS)


def speak(words, folder):
    """A file with the sentence, and when its last word ends."""
    german = any(w in words for w in ("Wie viel", "Plan ist"))
    path = os.path.join(folder, f"{abs(hash(words))}.wav")
    subprocess.run(["say", "-v", "Anna" if german else "Samantha", "-r", "180", "-o", path, "--data-format=LEI16@16000", words], check=True)
    sound = wave.open(path)
    samples = struct.unpack(f"<{sound.getnframes()}h", sound.readframes(sound.getnframes()))
    loud = [i for i in range(0, len(samples) - 160, 160) if max(map(abs, samples[i:i + 160])) > 500]
    return path, (loud[-1] + 160) / 16000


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
            if state["at"] >= len(chosen): return s.reply({})
            state["world"] = chosen[state["at"]][1]()
            words = chosen[state["at"]][0]
            sound, end = speak(words, sounds.name) if SPOKEN else (None, None)
            return s.reply({"request": words, "sound": sound, "spokenEnd": end, "apps": ["ChatGPT", "Claude", "Terminal", "Spotify", "Messages"]})
        w = state["world"]
        if s.path == "/pointer":
            place = next((i for i, t in enumerate(w.front.things) if t[1] == w.mouse), None)
            return s.reply({"id": None if place is None else w.number(w.front, place), "selection": w.selection})
        s.reply({"/project": {}, "/elsewhere": w.around()}.get(s.path) if s.path != "/screen" else w.screen(w.front))

    def do_POST(s):
        a = json.loads(s.rfile.read(int(s.headers["Content-Length"])))
        w, what = state["world"], s.path[1:]
        if what == "done": return s.done(a)
        if what == "move": return s.reply(w.move(a))
        if what == "look":
            w.moves.append({"tool": "look_at", **a})
            return s.reply(w.look(a))
        if what == "find": return s.reply({"files": []})
        if what == "command": return s.reply({"near": []})
        problem = {"press": lambda: w.press(a["id"]), "set": lambda: w.set(a["id"], a.get("text", "")),
                   "type": lambda: w.type(a.get("text", "")), "key": lambda: w.key(a.get("text", ""))}[what]()
        s.reply({"error": problem} if problem else {})

    def done(s, a):
        w = state["world"]
        good = not a.get("asked") and bool(chosen[state["at"]][2](w, a["said"]))
        state["all"].append((good, float(a["first"] or 0), float(a["seconds"]), int(a["turns"]), float(a["dollars"]), bool(a.get("asked"))))
        print(f"{'OK ' if good else 'BAD'} first {a['first'] or '-':>5} s, whole {a['seconds']:>4} s, {a['turns']} turns | {chosen[state['at']][0]} | "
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
    if os.environ.get("LOUD") or len(state["all"]) < len(chosen): print(open(log.name).read()[-9000 if os.environ.get("LOUD") else -600:])
every = state["all"]
if every:
    firsts = sorted(x[1] for x in every if x[1])
    if SPOKEN and firsts:
        print(f"## last word to first action: median {statistics.median(firsts):.2f} s, 90 % under {firsts[min(len(firsts) - 1, int(len(firsts) * .9))]:.2f} s")
    print(f"## {model}: {sum(x[0] for x in every)}/{len(every)} done, asked {sum(x[5] for x in every)} times, first action {statistics.median(x[1] for x in every):.2f} s, "
          f"whole errand {statistics.median(x[2] for x in every):.1f} s, {sum(x[3] for x in every)} turns, {sum(x[4] for x in every):.4f} dollars")
