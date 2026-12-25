"""Writes config/models.lock with the exact files, sizes and checksums Hugging Face reports.

    python3 research/make_lock.py
"""
import json, urllib.request
from pathlib import Path

MODELS = [  # id, name, repository, revision, files, format, resident MB (measured, docs/progress/local.md), default, for the user
    ("holo-3.1-4b", "Holo 3.1 4B", "mradermacher/Holo-3.1-4B-GGUF", "72283b3a",
     ["Holo-3.1-4B.Q4_K_M.gguf", "Holo-3.1-4B.mmproj-Q8_0.gguf"], "tools", 4200, True,
     "Made for using a computer. Good at short, clear tasks in the app that's open"),
]
result = []
for id, name, repository, start, files, form, memory, default, about in MODELS:
    with urllib.request.urlopen(f"https://huggingface.co/api/models/{repository}?blobs=true") as answer:
        info = json.load(answer)
    assert info["sha"].startswith(start), f"{repository} has changed: {info['sha']}"
    found = {f["rfilename"]: f for f in info["siblings"]}
    result.append({
        "id": id, "displayName": name, "role": "action", "runtime": "llamaCpp", "actionFormat": form,
        "repository": repository, "revision": info["sha"],
        "license": info["cardData"]["license"].upper(),
        "files": [{"path": f, "url": f"https://huggingface.co/{repository}/resolve/{info['sha']}/{f}",
                   "sha256": found[f]["lfs"]["sha256"], "bytes": found[f]["size"]} for f in files],
        "residentMegabytes": memory, "isDefault": default, "about": about})
path = Path(__file__).parent.parent / "config/models.lock"
path.parent.mkdir(exist_ok=True)
path.write_text(json.dumps({"version": 1, "models": result}, indent=2) + "\n")
print(path.read_text()[:900])
