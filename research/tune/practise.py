"""Holo practises: it does invented tasks on its own, a referee looks at every step, and what it gets wrong becomes a lesson with the right answer. Then it
learns from those (train.py) and practises again. A mistake that's never made in the exam by chance would never be found otherwise.

    python3 research/tune/practise.py SERVER OUT.jsonl MINUTES SEED [PUPILS]      SERVER: a llama-server with -np PUPILS

The same settings as for make_examples.py: EVERYDAY, SUMS, LOCKED, GERMAN. TASKS=50: every pupil gets so many, the same ones each time, to compare two
trained states. MINUTES doesn't count then.
"""
import collections, json, os, random, sys, threading, time, urllib.request
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_examples as lessons

server, out, minutes, seed = sys.argv[1], sys.argv[2], float(sys.argv[3]), int(sys.argv[4]); pupils = int(sys.argv[5]) if len(sys.argv) > 5 else 4
fixed = int(os.environ.get("TASKS", 0)); whole = [0, 0]
until, lock = time.time() + minutes * 60, threading.Lock(); right, asked, wrong, shown, broken = collections.Counter(), collections.Counter(), [], [], 0

def pupil(x, kind="", goal=""):
    body = {"messages": x["messages"][:2], "temperature": 0, "max_tokens": 160, "chat_template_kwargs": {"enable_thinking": False}}
    request = urllib.request.Request(server + "/v1/chat/completions", data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
    return (json.load(urllib.request.urlopen(request, timeout=90))["choices"][0]["message"].get("content") or "").strip()
def note(kind, goal, good, x, said):
    with lock:
        asked[kind, goal] += 1; right[kind, goal] += good
        if not good: shown.append((kind + " " + goal, x["messages"][1]["content"].split("Request: ")[1][:170].replace("\n", " "), said[:110].replace("\n", " / "), x["messages"][2]["content"][:110].replace("\n", " / ")))
pupil.note = note

def work(number):
    global broken
    r = random.Random(seed * 1000 + number); count = 0
    while count < fixed if fixed else time.time() < until:
        count += 1
        if fixed: r = random.Random(f"{seed} {number} {count}")
        try:
            if r.random() < lessons.MOVES:
                new = lessons.direct(r, pupil)
                with lock: wrong.extend(new); whole[0] += not new; whole[1] += 1
            elif r.random() < .11:
                for x in lessons.simple(r):
                    said = pupil(x); good = lessons.fits(said, x["messages"][2]["content"].split("\n")) is not None; note("simple", "simple", good, x, said)
                    with lock: whole[0] += good; whole[1] += 1
                    if not good:
                        with lock: wrong.append(x)
            else:
                new = lessons.episode(r, pupil)
                with lock: wrong.extend(new); whole[0] += not new; whole[1] += 1
        except LookupError: pass
        except Exception as e:
            with lock: broken += 1
            if broken > 60: raise
threads = [threading.Thread(target=work, args=(i,)) for i in range(pupils)]
for t in threads: t.start()
for t in threads: t.join()
kept = []
for x in wrong:
    try: lessons.check(x); kept.append(x)
    except AssertionError: pass
with open(out, "w") as f: f.writelines(json.dumps(x, ensure_ascii=False) + "\n" for x in kept)
total, good = sum(asked.values()), sum(right.values())
print(f"{whole[0]} of {whole[1]} tasks without a mistake, {whole[0] / max(whole[1], 1):.1%}")
print(f"{total} steps, {good / max(total, 1):.1%} right, {len(kept)} lessons from what went wrong, {broken} tasks broken off")
for (kind, goal), n in sorted(asked.items(), key=lambda k: right[k[0]] / k[1]):
    if n >= 12 and right[kind, goal] / n < .93: print(f"   {right[kind, goal] / n:4.0%} of {n:4}  {kind} {goal}")
with open(out + ".txt", "w") as f: f.writelines(f"{what} | {request} | said: {said} | right: {better}\n" for what, request, said, better in shown)
for what, request, said, better in random.Random(1).sample(shown, min(14, len(shown))): print(f"   - {request} | said: {said} | right: {better}")
