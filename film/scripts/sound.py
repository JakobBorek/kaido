"""Writes the film's sound: a voice and a few quiet noises of what happens on the screen. No music, on the user's wish.

    python3 scripts/sound.py public/sfx/film.wav

The voice comes from voice.py (film/out/voice). `moments.json` holds when what happens in each recording, in seconds; `src/shots.json` how long each shot is.
"""
import json
import pathlib
import sys
import wave

import numpy as np

RATE, FPS = 48_000, 30
HERE = pathlib.Path(__file__).parent
shots = json.loads((HERE / "../src/shots.json").read_text())
moments = json.loads((HERE / "moments.json").read_text())
random = np.random.default_rng(7)
start, total = {}, 0
for name, shot in shots.items():
    start[name] = total / FPS
    total += shot["length"]
LENGTH = total / FPS
out = np.zeros((int(LENGTH * RATE), 2))
wet = np.zeros_like(out)


def time(seconds): return np.arange(int(seconds * RATE)) / RATE


def put(sound, at, gain=1.0, pan=0.0, room=0.0):
    i = int(at * RATE)
    if i < 0 or i >= len(out): return
    n = min(len(sound), len(out) - i)
    stereo = np.stack([sound[:n] * np.cos((pan + 1) * np.pi / 4), sound[:n] * np.sin((pan + 1) * np.pi / 4)], 1) * gain * 1.4
    out[i:i + n] += stereo
    if room: wet[i:i + n] += stereo * room


def band(signal, low=None, high=None):
    f = np.fft.rfftfreq(len(signal), 1 / RATE)
    s = np.fft.rfft(signal)
    if low: s *= 1 / (1 + (low / np.maximum(f, 1)) ** 6)
    if high: s *= 1 / (1 + (f / high) ** 6)
    return np.fft.irfft(s, len(signal))


def noise(seconds): return random.uniform(-1, 1, int(seconds * RATE))


def midi(n): return 440 * 2 ** ((n - 69) / 12)


def kick():
    t = time(0.32)
    return np.tanh(np.sin(2 * np.pi * (48 * t + 5.2 * (1 - np.exp(-t * 34)))) * np.exp(-t * 9) * 1.7) + noise(0.32) * np.exp(-t * 700) * 0.25


def clap():
    t = time(0.24)
    env = sum(np.where(t >= d, np.exp(-(t - d) * 60), 0) for d in (0, 0.011, 0.022)) + 0.5 * np.exp(-t * 22)
    return band(noise(0.24), 900, 6500) * env * 0.7


def hat(length=0.05): return band(noise(length + 0.05), 7500) * np.exp(-time(length + 0.05) * 3 / length)


def pluck(note, seconds=0.5, bright=1.0):
    t, f = time(seconds), midi(note)
    return sum(np.sin(2 * np.pi * f * k * t + k) / k * np.exp(-t * (5 + 3.4 * k / bright)) for k in range(1, 9)) * (1 - np.exp(-t * 900)) * 0.5


def bass(note, seconds):
    t, f = time(seconds), midi(note)
    tone = np.sin(2 * np.pi * f * t) + 0.45 * np.sin(4 * np.pi * f * t) + 0.18 * np.sin(6 * np.pi * f * t)
    return np.tanh(tone * 1.3) * np.minimum(1, t * 200) * np.clip((seconds - t) * 40, 0, 1) * 0.55


def pad(notes, seconds, soft=1400, attack=0.5):
    t, sound = time(seconds), 0
    for n in notes:
        for cents in (-7, 0, 6):
            phase = (midi(n) * 2 ** (cents / 1200) * t + random.random()) % 1
            sound = sound + (phase * 2 - 1)
    env = np.minimum(1, t / attack) * np.clip((seconds - t) / 0.45, 0, 1)
    return band(sound, 120, soft) * env / len(notes) * 0.45


def whoosh(seconds=0.4, up=True):
    t = np.linspace(0, 1, int(seconds * RATE))
    a, b = band(noise(seconds), 300, 1500), band(noise(seconds), 2000, 9000)
    m = t if up else 1 - t
    return (a * (1 - m) + b * m) * np.sin(np.pi * t) ** 2 * 1.3


def click(pitch=1.0):
    t = time(0.05)
    return (noise(0.05) * np.exp(-t * 900) * 0.7 + np.sin(2 * np.pi * 1900 * pitch * t) * np.exp(-t * 260) * 0.6)


def thock():
    t = time(0.2)
    return np.sin(2 * np.pi * (150 * t + 1.6 * (1 - np.exp(-t * 60)))) * np.exp(-t * 26) + noise(0.2) * np.exp(-t * 300) * 0.5


def impact(seconds=2.2):
    t = time(seconds)
    return np.tanh(np.sin(2 * np.pi * (38 * t + 6 * (1 - np.exp(-t * 14)))) * np.exp(-t * 2.4) * 1.8) + band(noise(seconds), 200, 5000) * np.exp(-t * 5) * 0.35


def scratch(seconds, soft=False):
    t = time(seconds)
    return band(noise(seconds), 1800 if soft else 1100, 6000 if soft else 3600) * (0.45 + 0.55 * np.abs(np.sin(t * 46))) * np.sin(np.pi * t / seconds) ** 0.5 * 0.5


def chime(notes, at, gain=0.3, gap=0.05):
    for i, n in enumerate(notes): put(pluck(n, 1.4, 2.4), at + i * gap, gain, (-1) ** i * 0.4, 0.8)


def at(scene, moment):
    """When something in a recording is on the screen in the film."""
    value = moments[scene][moment]
    return [start[scene] + v for v in value] if isinstance(value, list) else start[scene] + value


# The two keys that start it, and the light that answers.
for f, p in ((34, 0.1), (40, 0.35)): put(thock(), f / FPS, 0.62, p, 0.12); put(click(0.55), f / FPS, 0.34, p, 0.1)
for f, p in ((54, 0.1), (55, 0.35)): put(click(0.8), f / FPS, 0.25, p, 0.1)

for name in moments:
    if "closes" in moments[name]:
        put(whoosh(0.34, up=False), at(name, "closes") - 0.05, 0.85); put(thock(), at(name, "closes") + 0.22, 0.7, 0, 0.3)
    for t in moments[name].get("clicks", []): put(click(), start[name] + t, 0.6, 0.1)
    for a, b in moments[name].get("typing", []):
        t = a
        while t < b: put(click(0.66 + random.random() * 0.16), start[name] + t, 0.16, 0.15); t += 0.055 + random.random() * 0.035
    for t, n in moments[name].get("marker", []): put(scratch(n), start[name] + t, 0.42, 0.25)
    for t, n in moments[name].get("pencil", []): put(scratch(n, True), start[name] + t, 0.42, -0.1)
put(whoosh(0.5), at("dinner", "sent"), 0.55)
flight = at("rocket", "flies")
rumble = band(noise(3.0), 50, 420) * np.sin(np.linspace(0, np.pi, int(3.0 * RATE))) ** 0.7
put(rumble, flight - 0.15, 1.5, -0.2, 0.4)
put(whoosh(1.6), flight + 0.7, 0.8, 0.3, 0.3)

# The lid closes, and the end rings out.
last = start["end"]
put(thock(), last + 58 / FPS, 1.0, 0, 0.35)

# A room around the noises.
tail = time(1.1)
for side in range(2):
    impulse = band(random.normal(size=len(tail)), 250, 5200) * np.exp(-tail * 6.5)
    impulse /= np.sqrt(np.sum(impulse ** 2))
    size = len(out) + len(impulse)
    out[:, side] += np.fft.irfft(np.fft.rfft(wet[:, side], size) * np.fft.rfft(impulse, size), size)[:len(out)] * 0.35
out *= 0.16 / max(np.percentile(np.abs(out), 99.9), 1e-6)

# The voice, in front of everything. While it speaks, the noises step back.
lines = json.loads((HERE / "voice.json").read_text())["lines"]
speech = np.zeros(len(out))
for index, line in enumerate(lines):
    with wave.open(str(HERE / f"../out/voice/{index:02d}.wav")) as file:
        rate, data = file.getframerate(), np.frombuffer(file.readframes(file.getnframes()), "<i2") / 32768
    count = int(len(data) * RATE / rate)
    # Exactly twice as many samples, by way of the spectrum.
    spectrum = np.fft.rfft(data)
    whole = np.zeros(count // 2 + 1, complex); whole[:len(spectrum)] = spectrum[:len(whole)]
    data = np.fft.irfft(whole, count) * count / len(data)
    # Each line equally loud, soft edges, a little less mud and a little more air.
    data = band(data, 75) + 0.16 * band(data, 5200)
    edge = int(0.012 * RATE); data[:edge] *= np.linspace(0, 1, edge); data[-edge * 4:] *= np.linspace(1, 0, edge * 4)
    level = np.sqrt(np.mean(data[np.abs(data) > 0.02] ** 2))
    data = np.tanh(data * 0.17 / level * 1.25) / 1.25
    i = int((start[line["shot"]] + line["at"]) * RATE)
    n = min(len(data), len(speech) - i); speech[i:i + n] += data[:n]
envelope = np.convolve(np.abs(speech), np.ones(int(0.12 * RATE)) / int(0.12 * RATE), "same")
out *= (1 - 0.55 * np.clip(envelope / 0.05, 0, 1))[:, None]
tail = time(0.5)
room = band(random.normal(size=len(tail)), 300, 4200) * np.exp(-tail * 13); room /= np.sqrt(np.sum(room ** 2))
size = len(speech) + len(room)
near = np.fft.irfft(np.fft.rfft(speech, size) * np.fft.rfft(room, size), size)[:len(speech)]
out += (speech + 0.045 * near)[:, None]
out *= 0.89 / max(np.abs(out).max(), 1e-6)
n = int(0.5 * RATE); out[-n:] *= np.linspace(1, 0, n)[:, None] ** 1.5
with wave.open(sys.argv[1], "wb") as file:
    file.setnchannels(2)
    file.setsampwidth(2)
    file.setframerate(RATE)
    file.writeframes((out * 32767).astype("<i2").tobytes())
print(f"{LENGTH:.1f} s, starts {', '.join(f'{k} {v:.2f}' for k, v in start.items())}")
