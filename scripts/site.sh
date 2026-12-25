#!/bin/bash
# Puts the website together in build/site: the page from site/, with the versions from site/updates/releases.json.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
rm -rf build/site; mkdir -p build/site
# Only these, by name: other programs leave notes in the folder.
rsync -a --exclude '.*' site/{index.html,style.css,script.js,vercel.json,assets,updates} build/site/
python3 - <<'PY'
import datetime, hashlib, html, json, pathlib, re, subprocess
repo = re.search(r'source = URL\(string: "([^"]+)"\)', pathlib.Path("Sources/WingsuitCore/Environment.swift").read_text()).group(1)
orb = re.search(r'<path d="(M 236\.0[^"]+)"', pathlib.Path("assets/AppIcon.svg").read_text()).group(1)
releases = sorted(json.loads(pathlib.Path("site/updates/releases.json").read_text())["releases"], key=lambda r: -r["build"])
newest = releases[0]
rows = []
for release in releases:
    day = datetime.date.fromisoformat(release["date"])
    notes = " ".join(html.escape(note) for note in release["notes"])
    rows.append(f'<li><strong>{release["version"]}</strong><time datetime="{release["date"]}">{day.day} {day:%B %Y}</time><p>{notes}</p></li>')
seconds = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", "site/assets/film.mp4"], capture_output=True, text=True).stdout.strip()
page = pathlib.Path("build/site/index.html")
text = page.read_text()
for name, value in {
    "ORB": orb, "REPO": repo, "DMG": f"{repo}/releases/latest/download/Kaido.dmg", "VERSION": newest["version"],
    "DMG_SIZE": f'{newest["dmgSize"] / 1e6:.0f} MB', "FILM_SECONDS": str(round(float(seconds or 48))), "VERSIONS": "".join(rows),
}.items():
    text = text.replace("{{" + name + "}}", value)
assert "{{" not in text, "something isn't filled in"
# Every file has its content in its address. Browsers keep what they have, and somebody saw a picture of weeks ago.
site = page.parent
def stamped(name):
    return f"{name}?{hashlib.sha256((site / name).read_bytes()).hexdigest()[:10]}"
def stamp(text):
    return re.sub(r'(?<=["(/])((?:assets/[\w./-]+|style\.css|script\.js))(?=[")])', lambda m: stamped(m.group(1)), text)
style = site / "style.css"
style.write_text(stamp(style.read_text()))
page.write_text(stamp(text))
PY
say "The website is in build/site"
