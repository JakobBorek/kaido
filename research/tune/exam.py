"""What a trained model can do: whole tasks from the first screen to the last step, in the short form it has learned.

    python3 research/tune/exam.py MODEL_FOLDER [TRAINED_FOLDER]      with mlx-lm
    SERVER=http://127.0.0.1:PORT python3 research/tune/exam.py       through llama-server, as in the app

    EXAM=2: other apps, which are in no lesson (tasks2.py). EXAM=3: more of them, for the end (tasks3.py). LIMIT: seconds. ONLY=0,2: some of the tasks.
exam_original.py gives the same tasks to a model that hasn't learned anything, in its own form.
"""
import json, os, re, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from window import World, T, meant, seen
# As in the app: a caption never counts when there's a control with the same name (SmallModel.Screen.meant).
plain_find = World.find
def find(s, a):
    e, why = plain_find(s, a)
    if e and e[1] == "text":
        same = [x for x in s.els() if x[1] != "text" and x[2] == e[2]]
        if len(same) == 1: return same[0], None
    return e, why
World.find = find
if os.environ.get("EXAM") == "2":
    from tasks2 import T2 as T
if os.environ.get("EXAM") == "3":
    from tasks3 import T3 as T
SERVER = os.environ.get("SERVER")  # an address: then the app's own engine takes the exam
if not SERVER:
    import mlx.core as mx
    from mlx_lm import load, stream_generate
    from mlx_lm.sample_utils import make_sampler
    sampler = make_sampler(temp=0.0)
    model, tok = load(sys.argv[1], adapter_path=sys.argv[2] if len(sys.argv) > 2 else None)
start = time.time(); limit = float(os.environ.get("LIMIT", "100")); only = os.environ.get("ONLY"); speeds = []
def ask(page):
    if SERVER:
        import urllib.request
        t = time.time(); body = {"messages": [{"role": "system", "content": "Kaido"}, {"role": "user", "content": page}], "temperature": 0, "max_tokens": 120, "chat_template_kwargs": {"enable_thinking": False}}
        r = json.load(urllib.request.urlopen(urllib.request.Request(SERVER + "/v1/chat/completions", data=json.dumps(body).encode(), headers={"Content-Type": "application/json"}), timeout=120))
        speeds.append(time.time() - t); return (r["choices"][0]["message"].get("content") or "").strip()
    p = tok.apply_chat_template([{"role": "system", "content": "Kaido"}, {"role": "user", "content": page}], add_generation_prompt=True, enable_thinking=False)
    t = time.time(); out = "".join(r.text for r in stream_generate(model, tok, p, max_tokens=120, sampler=sampler)); speeds.append(time.time() - t); return out.replace("<|im_end|>", "").strip()
def read(line):
    m = re.match(r'(press|set) "([^"]*)" (e\d+) ?(.*)$', line)
    if m: return ("ax_press" if m[1] == "press" else "ax_set_value"), {"element": m[2], "element_id": m[3], **({"text": m[4]} if m[1] == "set" else {})}
    word, _, rest = line.partition(" ")
    return {"open": ("open_app", {"name_or_bundle_id": rest}), "web": ("open_url", {"url": rest}), "done": ("task_done", {"summary": rest}), "ask": ("ask_user", {"question": rest}), "scroll": ("scroll", {"scroll_direction": rest}), "key": ("key", {"text": rest}), "type": ("type", {"text": rest}), "look": ("screenshot", {})}.get(word, ("?", {"text": line}))
ok = n = 0
for i, (task, page0, good) in enumerate(T):
    if only and str(i) not in only.split(","): continue
    if time.time() - start > limit: print("TIME IS UP"); break
    w = page0() if callable(page0) else World(page0); said = None; trace = []; done = []; last = [None, "", 0]; n += 1
    for turn in range(8):
        page = w.text() + f"\n\nRequest: {task}" + ("\n\nDone so far:\n" + "\n".join(f"{k}. {d}" for k, d in enumerate(done, 1)) if done else "")
        answer = ask(page); before = seen(w)
        for line in answer.split("\n"):
            name, a = read(line); trace.append(line[:46])
            if name in ("task_done", "ask_user"): said = a.get("summary") or a.get("question") or ""; break
            if name == "?": said = line; break
            a = meant(w, a, before); e = w.find(a)[0]; label = before.get(f"e{e[0]}", e[2]) if e else a.get("element"); label = w.v["To"] if e and e[2] == "To" and "To" in w.v else label; res = w.do(name, a)
            what = {"ax_press": f'clicked "{label}"', "ax_set_value": f'put "{a.get("text")}" into "{label}"', "open_app": f'opened {a.get("name_or_bundle_id")}', "open_url": f'opened {a.get("url")}', "key": f'pressed {a.get("text")}', "type": f'typed "{a.get("text")}"', "scroll": f'scrolled {a.get("scroll_direction")}', "screenshot": "looked at the screen"}.get(name, name)
            key = line if name == "ax_press" and not res.startswith("Failed") else None
            if key and key == last[0]: last[2] += 1; done[-1] = f"{last[1]}, {last[2]} times in all"
            else: last[:] = [key, what, 1]; done.append(what if not res.startswith("Failed") else f"tried this, but it did not work: {what}. {res[8:]}")
        if said is not None: break
    where = getattr(page0, "__name__", page0); g = bool(good(w, said or "")); ok += g; print(f"{'OK ' if g else 'BAD'} [{where}] {task} | {' > '.join(trace)[:330]}", flush=True)
print(f"## {ok}/{n} tasks, median step {sorted(speeds)[len(speeds)//2]:.2f}s, fastest {min(speeds):.2f}s", flush=True)
