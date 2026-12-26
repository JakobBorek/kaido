"""Writes config/models.lock with the exact files, sizes and checksums Hugging Face reports.

    python3 research/make_lock.py [FOLDER]

FOLDER has what was learned (research/tune): an add-on for each trained model. Without it the trained models that are in the list already
stay as they are.
"""
import hashlib, json, re, sys, urllib.request
from pathlib import Path

ROOT = Path(__file__).parent.parent
path = ROOT / "config/models.lock"
before = {m["id"]: m for m in json.loads(path.read_text())["models"]} if path.exists() else {}
source = re.search(r'let source = URL\(string: "(https://github.com/[^"]+)"', (ROOT / "Sources/WingsuitCore/Environment.swift").read_text())[1]

HOLO = ("mradermacher/Holo-3.1-4B-GGUF", "72283b3a", ["Holo-3.1-4B.Q4_K_M.gguf", "Holo-3.1-4B.mmproj-Q8_0.gguf"])
TINY = ("mradermacher/Holo-3.1-0.8B-GGUF", "a78bdf30", ["Holo-3.1-0.8B.Q6_K.gguf", "Holo-3.1-0.8B.mmproj-Q8_0.gguf"])
MODELS = [  # id, name, (repository, revision, files), what it learned (the first part it can't do without), resident MB (measured, docs/progress/local.md), default, for the user
    ("holo-kaido-4b", "Holo for Kaido", HOLO, ["holo-kaido-4b-1.lora.gguf", "holo-kaido-4b-moves-1.lora.gguf"], 4200, True, "Trained for Kaido: quicker, better at finding its way around apps, and it knows the ways that need no click"),
    ("holo-kaido-0.8b", "Holo for Kaido, small", TINY, ["holo-kaido-0.8b-1.lora.gguf"], 1100, False, "The quickest. For short, clear tasks"),
    ("holo-3.1-4b", "Holo 3.1 4B", HOLO, [], 3700, False, "The original, made for using any computer"),
]
# What the app makes of a file once it's here (ModelDiet.swift), always the same. ModelDietTests prints it for a new file.
SLIM = {"Holo-3.1-4B.Q4_K_M.gguf": ("d4d3145d0c4d0b5ac500ada93a3fac70415acac08acf9f08e4f351d775d34315", 2527518080),
        "Holo-3.1-0.8B.Q6_K.gguf": ("8d8f5423822bede7d900785bdec240501e811b2b70237a7b07fdc4fd9f8cd3b9", 554555904)}
result, known = [], {}
for id, name, (repository, start, files), learned, memory, default, about in MODELS:
    if repository not in known:
        with urllib.request.urlopen(f"https://huggingface.co/api/models/{repository}?blobs=true") as answer:
            known[repository] = json.load(answer)
    info = known[repository]
    assert info["sha"].startswith(start), f"{repository} has changed: {info['sha']}"
    found = {f["rfilename"]: f for f in info["siblings"]}
    parts = [{"path": f, "url": f"https://huggingface.co/{repository}/resolve/{info['sha']}/{f}",
              "sha256": found[f]["lfs"]["sha256"], "bytes": found[f]["size"],
              **({"slim": dict(zip(("sha256", "bytes"), SLIM[f]))} if f in SLIM else {})} for f in files]
    old = {f["path"]: f for f in before.get(id, {}).get("files", [])}
    for one in learned:
        file = Path(sys.argv[1]) / one if len(sys.argv) > 1 else None
        if file and file.exists():
            parts.append({"path": one, "url": f"{source}/releases/download/models-1/{one}",
                          "sha256": hashlib.sha256(file.read_bytes()).hexdigest(), "bytes": file.stat().st_size})
        elif one in old: parts.append(old[one])
        else: break
    if learned and len(parts) == len(files): print(f"{name} hasn't learned anything yet, so it isn't in the list"); continue
    result.append({
        "id": id, "displayName": name, "role": "action", "runtime": "llamaCpp", "actionFormat": "lines" if learned else "tools",
        "repository": repository, "revision": info["sha"], "license": info["cardData"]["license"].upper(), "files": parts,
        "residentMegabytes": memory, "isDefault": default, "about": about})
if not any(m["isDefault"] for m in result): result[0]["isDefault"] = True
path.parent.mkdir(exist_ok=True)
path.write_text(json.dumps({"version": 1, "models": result}, indent=2) + "\n")
for m in result: print(m["displayName"], [f["path"] for f in m["files"]], sum(f["bytes"] for f in m["files"]) // 10**6, "MB")
