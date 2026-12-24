"""When things happen in the film. A recording waits where somebody is still talking: `holds` in shots.json lists after which of its pictures,
for how many more, and over how many pictures it swings back and forth meanwhile, so nothing on it stands still.
"""
import json
import pathlib

HERE = pathlib.Path(__file__).parent
FPS = 30
SHOTS = json.loads((HERE / "../src/shots.json").read_text())
# Four beats are 64 pictures: 112.5 beats a minute. Every shot begins on a beat.
BEAT = 16
STARTS, TOTAL = {}, 0
for _name, _shot in SHOTS.items():
    STARTS[_name] = TOTAL
    TOTAL += _shot["length"]


def pictures(name, count, available):
    """For every picture of the shot, which one of the recording it shows."""
    result, source, holds = [], 1, {h[0]: h[1:] for h in SHOTS[name].get("holds", [])}
    while len(result) < count and source <= available:
        result.append(source)
        if source in holds:
            extra, swing = holds[source]
            result += [source - (swing - abs(k % (2 * swing) - swing)) for k in range(1, extra + 1)]
        source += 1
    while len(result) < count:
        k = len(result) - result.index(available)
        result.append(available - (8 - abs(k % 16 - 8)))
    return result[:count]


def moment(name, seconds):
    """When something from the recording is in the film, in seconds from its beginning."""
    frame = seconds * FPS
    return (STARTS[name] + frame + sum(h[1] for h in SHOTS[name].get("holds", []) if h[0] < frame)) / FPS
