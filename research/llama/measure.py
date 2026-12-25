"""Measures one model with llama-server: speed, memory and how often it hits the right control.

    scripts/quiet.sh research/llama/.venv/bin/python research/llama/measure.py \
        --name 4B --weights W.gguf --mmproj V.gguf --scenes 0-9 --out results.json [-- server options]
"""
import argparse, base64, io, json, os, re, secrets, statistics, subprocess, threading, time, urllib.request
from pathlib import Path

from PIL import Image

HERE = Path(__file__).parent
SYSTEM = (HERE / "gui-owl-system.txt").read_text()
ap = argparse.ArgumentParser()
for name in ("name", "weights", "mmproj", "out"):
    ap.add_argument("--" + name, required=True)
ap.add_argument("--scenes", default="0-29")
ap.add_argument("--pictures", default="build/grounding")
ap.add_argument("--width", type=int, default=1280)
ap.add_argument("--show", action="store_true")
ap.add_argument("--limit", type=float, default=170)
ap.add_argument("options", nargs="*")
args = ap.parse_args()

token = secrets.token_hex(16)
command = [str(HERE / "build/bin/llama-server"), "-m", args.weights, "--mmproj", args.mmproj, "--host",
           "127.0.0.1", "--port", "0", "-c", "16384", "-np", "1", "--no-webui", "--offline", "--jinja",
           *args.options]
began = time.time()
server = subprocess.Popen(command, stderr=subprocess.PIPE, stdout=subprocess.DEVNULL, text=True,
                          env={**os.environ, "LLAMA_API_KEY": token})
log, port = [], None
# Holding the quiet machine stops everyone's builds. Never for longer than three minutes.
threading.Timer(args.limit, lambda: (print("time is up", flush=True), server.kill(), os._exit(3))).start()
try:
    for line in server.stderr:
        log.append(line)
        if match := re.search(r"listening on http://127\.0\.0\.1:(\d+)", line):
            port = int(match[1])
            break
    assert port, "".join(log[-20:])
    threading.Thread(target=lambda: log.extend(server.stderr), daemon=True).start()

    def request(path, body=None):
        return urllib.request.urlopen(urllib.request.Request(
            f"http://127.0.0.1:{port}{path}", data=json.dumps(body).encode() if body else None,
            headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"}), timeout=300)

    while True:
        try:
            request("/health")
            break
        except Exception:
            assert server.poll() is None, "".join(log[-20:])
            time.sleep(0.05)
    loaded = time.time() - began

    def ask(text, picture):
        shown = Image.open(picture)
        if args.width != shown.width:
            shown = shown.resize((args.width, round(shown.height * args.width / shown.width)), Image.LANCZOS)
        data = io.BytesIO()
        shown.save(data, "JPEG", quality=85)
        url = "data:image/jpeg;base64," + base64.b64encode(data.getvalue()).decode()
        start, first, words, last = time.time(), None, "", {}
        body = {"messages": [{"role": "system", "content": SYSTEM}, {"role": "user", "content": [
            {"type": "text", "text": text}, {"type": "image_url", "image_url": {"url": url}}]}],
            "temperature": 0, "max_tokens": 200, "stream": True, "stream_options": {"include_usage": True}}
        for line in request("/v1/chat/completions", body):
            if not line.startswith(b"data: {"):
                continue
            chunk = json.loads(line[6:])
            last.update({k: chunk[k] for k in ("usage", "timings") if chunk.get(k)})
            piece = chunk["choices"][0]["delta"].get("content") if chunk.get("choices") else None
            if piece:
                first = first or time.time() - start
                words += piece
        return {"first": first, "total": time.time() - start, "text": words, **last}

    scenes = json.loads((Path(args.pictures) / "targets.json").read_text())
    (w, h), low_high = scenes["size"], args.scenes.split("-")
    runs, hits = [], []
    for scene in scenes["scenes"][int(low_high[0]):int(low_high[-1]) + 1]:
        for target in scene["targets"]:
            text = ("Please generate the next move according to the UI screenshot, instruction and previous "
                    f"actions.\n\nInstruction: {target['prompt']}\n\nPrevious actions:\nNo previous action.")
            run = ask(text, Path(args.pictures) / scene["file"])
            found = re.search(r'"coordinate"\s*:\s*\[\s*([\d.]+)\s*,\s*([\d.]+)', run["text"])
            x, y = (float(found[1]) / 1000 * w, float(found[2]) / 1000 * h) if found else (-1, -1)
            b = target["box"]
            run["hit"] = b[0] <= x <= b[2] and b[1] <= y <= b[3]
            run |= {"scene": scene["file"], "kind": scene["kind"], "prompt": target["prompt"], "at": [x, y], "box": b}
            runs.append(run)
            print(f"{time.time() - began:.1f}s first={run['first']:.2f} total={run['total']:.2f} cached={run['timings'].get('cache_n')} new={run['timings'].get('prompt_n')}", flush=True) if args.show else None
            if args.show or not run["hit"]:
                print("HIT " if run["hit"] else "MISS", scene["file"], target["prompt"], b, [round(x), round(y)],
                      repr(run["text"][-170:]))
    footprint = subprocess.run(["footprint", "-p", str(server.pid)], capture_output=True, text=True).stdout
    memory = re.search(r"Footprint:\s*([\d.]+ \w+)", footprint)
    warm = runs[1:]
    print(f"{len(runs)} runs in {time.time() - began:.0f} s", flush=True)
    summary = {
        "name": args.name, "width": args.width, "options": args.options, "load_s": round(loaded, 2), "n": len(runs),
        "hits": sum(r["hit"] for r in runs), "cold_first_s": round(runs[0]["first"], 2),
        "first_p50_s": round(statistics.median(r["first"] for r in warm), 2),
        "step_p50_s": round(statistics.median(r["total"] for r in warm), 2),
        "step_max_s": round(max(r["total"] for r in warm), 2),
        "tokens_per_s": round(statistics.median(r["timings"]["predicted_per_second"] for r in warm), 1),
        "prompt_tokens": runs[-1]["usage"]["prompt_tokens"], "cached": runs[-1]["timings"].get("cache_n"),
        "output_tokens_p50": statistics.median(r["usage"]["completion_tokens"] for r in warm),
        "memory": memory[1] if memory else None}
    print(json.dumps(summary))
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps({"summary": summary, "runs": runs}, indent=1))
finally:
    server.kill()
    server.wait()
    os._exit(0)
