"""Takes the edges from the quick pictures and everything else from the clean ones (see macbook.py).

    PYTHON film/scripts/edges.py film/out/clean film/out/edges film/out/corners film/public/mac [export:150 …]

What the laptop shows stays as it is in the clean picture: nothing on it has steps, and it's sharper there.
"""
import json
import multiprocessing
import pathlib
import sys

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter

clean, edges, corners, target = map(pathlib.Path, sys.argv[1:5])


def join(job):
    shot, file, corner = job
    base = Image.open(clean / shot / file).convert("RGB")
    out = target / shot / file; out.parent.mkdir(parents=True, exist_ok=True)
    other = edges / shot / file
    if not other.exists():
        base.save(out, quality=97, subsampling=0); return 0
    grey = base.convert("L")
    # How much brightness changes within two pixels: hardly at all on metal, a lot at an edge.
    change = np.asarray(ImageChops.subtract(grey.filter(ImageFilter.MaxFilter(5)), grey.filter(ImageFilter.MinFilter(5))), np.float32)
    mask = Image.fromarray((np.clip((change - 26) / 40, 0, 1) * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(1.2))
    if corner:
        screen = Image.new("L", base.size, 0)
        ImageDraw.Draw(screen).polygon([tuple(c) for c in corner], fill=255)
        mask = ImageChops.subtract(mask, screen.filter(ImageFilter.MinFilter(5)).filter(ImageFilter.GaussianBlur(1)))
    Image.composite(Image.open(other).convert("RGB"), base, mask).save(out, quality=97, subsampling=0)
    return 1


if __name__ == "__main__":
    only = [(n, int(f)) for n, f in (o.split(":") for o in sys.argv[5:])]
    jobs = []
    for folder in sorted(p for p in clean.iterdir() if p.is_dir() and (corners / f"{p.name}.json").exists()):
        places = json.loads((corners / f"{folder.name}.json").read_text())
        for picture in sorted(folder.glob("*.jpg")):
            number = int(picture.stem)
            if number > len(places) or (only and (folder.name, number) not in only): continue
            jobs.append((folder.name, picture.name, places[number - 1]))
    with multiprocessing.Pool(6) as pool:
        print(f"{sum(pool.map(join, jobs, 8))} of {len(jobs)} pictures joined")
