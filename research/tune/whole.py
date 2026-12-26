"""The whole app takes the exam: Kaido's real engine and a real model, on a Mac that only exists here. No window, so also with the screen locked.

    python3 research/tune/whole.py KAIDO_BINARY http://127.0.0.1:PORT/v1 trained-holo      EXAM=1, 2 or 3, "unclear" (it should ask), "mixed" (two languages), "mail" (somebody else's is open), "chat" (Return sends), or random with COUNT and SEED; ONLY=0,2; "small-…" for a model that isn't trained

KAIDO_BINARY is a debug build (scripts/build.sh --product Wingsuit). PORT is a llama-server with the model. Buying asks for approval, which is
always declined here, so a card for it counts as done right.
"""
import http.server, json, os, subprocess, sys, tempfile, threading
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import window
from tasks2 import T2
from tasks3 import T3
from tasks_random import some, UNCLEAR
from tasks_mixed import CHAT, MAIL, MIXED

binary, endpoint, name = sys.argv[1:4]; exam = os.environ.get("EXAM", "1"); only = os.environ.get("ONLY")
tasks = [t for i, t in enumerate({"1": window.T, "2": T2, "3": T3, "unclear": UNCLEAR, "mixed": MIXED, "mail": MAIL, "chat": CHAT, "random": some(int(os.environ.get("COUNT", "40")), int(os.environ.get("SEED", "1")))}[exam]) if not only or str(i) in only.split(",")]
# PASSES=2: everything twice in one go. The second time the app knows what it found behind the tabs of each app the first time.
passes = int(os.environ.get("PASSES", "1")); each = len(tasks); tasks *= passes
if passes > 1: os.environ["IMAGINED_PLACES"] = tempfile.mkdtemp()
state = {"at": -1, "world": None, "right": 0, "times": [], "all": []}

def things(w):
    out = []
    for e in w.els():
        i, kind, label = e[:3]; value = w.v.get((i, label)) if len(e) > 3 else w.v.get(label) if kind not in ("Button", "text") else None
        t = {"id": f"e{i}", "kind": "RadioButton" if kind == "Tab" else kind, "label": label, "value": value}
        if kind in ("Tab", "RadioButton"): t["isSelected"], t["value"] = value == "on", None
        if kind in ("Row", "Cell") and value in ("on", "off"): t["isSelected"], t["value"] = value == "on", None
        if label == "To" and len(e) == 3: t["label"] = ""
        out.append(t)
    return out
class Mac(http.server.BaseHTTPRequestHandler):
    def log_message(s, *a): pass
    def reply(s, what):
        out = json.dumps(what).encode(); s.send_response(200); s.send_header("Content-Length", str(len(out))); s.end_headers(); s.wfile.write(out)
    def do_GET(s):
        if s.path == "/next":
            state["at"] += 1
            if state["at"] >= len(tasks): return s.reply({})
            task, start, _ = tasks[state["at"]]; state["world"] = start() if callable(start) else window.World(start); return s.reply({"request": task})
        w = state["world"]; s.reply({"app": getattr(w, "app", "Practice"), "window": getattr(w, "window", "Kaido Practice"), "things": things(w)})
    def do_POST(s):
        a = json.loads(s.rfile.read(int(s.headers["Content-Length"]))); w = state["world"]; what = s.path[1:]
        if what == "done": return s.done(a)
        if what in ("press", "set"):
            label = next((e[2] for e in w.els() if f"e{e[0]}" == a["id"]), "")
            r = w.do({"press": "ax_press", "set": "ax_set_value"}[what], {"element_id": a["id"], "element": label, "text": a.get("text", "")})
        elif what == "key" and hasattr(w, "key"): w.key(a.get("text", "")); r = "Done"
        else: r = w.do(what, a) if what == "type" else "Done"
        s.reply({"offered": w.offered} if r == "Failed: menu" else {"error": r[8:]} if r.startswith("Failed") else {})
    def done(s, a):
        task, start, good = tasks[state["at"]]; w = state["world"]; w.apps = [x for x in a["opened"].split("\n") if x]; g = bool(good(w, a["said"])) or ("buy" in task.lower() or exam == "random") and bool(a["cards"])
        if not g and os.environ.get("VALUES"): print("    ", {k: v for k, v in w.v.items() if v}, "sent:", getattr(w, "sent", None))
        state["right"] += g; state["times"].append(float(a["seconds"])); state["all"].append((g, float(a["seconds"]), int(a["turns"]))); where = getattr(start, "__name__", start)
        print(f"{'OK ' if g else 'BAD'} {a['seconds']:>5}s {a['turns']:>2} turns [{where}] {task} | {a['steps'][:300]} | {a['said'][:110]!r}" + (f" | CARD {a['cards'][:80]}" if a["cards"] else ""), flush=True); s.reply({})
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Mac); threading.Thread(target=server.serve_forever, daemon=True).start()
try: subprocess.run([binary, "--imagine", f"http://127.0.0.1:{server.server_port}", endpoint, name], timeout=float(os.environ.get("LIMIT", "900")))
except subprocess.TimeoutExpired: print("the time is up")
print(f"## whole app, exam {exam}: {state['right']}/{len(state['times'])} tasks, usually {sorted(state['times'])[len(state['times']) // 2]:.1f} s for a whole task")
for i in range(passes) if passes > 1 else []:
    part = state["all"][i * each:(i + 1) * each]
    if part: print(f"## pass {i + 1}: {sum(x[0] for x in part)}/{len(part)} right, {sum(x[1] for x in part) / len(part):.2f} s and {sum(x[2] for x in part) / len(part):.2f} turns on the mean")
