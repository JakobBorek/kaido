"""Mixes the film's sound and works out when each word is on the screen.

    python3 film/scripts/sound.py film/public/sfx/film.wav [--voice]

The voice (film/audio/0*.mp3) and the music were made with speech and music models in the user's Lovable account; what's said and when is in
film/src/film.json. The music's drop is at 14.0 seconds, where the rocket takes off, its last beat at 20.4. The voice stays completely dry.
With --voice only the voice, to check it. Also writes film/src/captions.json.
"""
import json
import pathlib
import re
import subprocess
import sys
import wave

import numpy as np

HERE = pathlib.Path(__file__).parent
AUDIO = HERE / "../audio"
RATE, FPS = 48_000, 30
film = json.loads((HERE / "../src/film.json").read_text())
LENGTH = film["length"] / FPS
random = np.random.default_rng(7)


def load(name):
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", str(AUDIO / f"{name}.mp3"), "-ar", str(RATE), "-ac", "2", "-f", "f32le", "-"], capture_output=True, check=True).stdout
    return np.frombuffer(raw, "<f4").reshape(-1, 2).astype(float)


def band(signal, low=None, high=None):
    f, s = np.fft.rfftfreq(len(signal), 1 / RATE), np.fft.rfft(signal)
    if low: s *= 1 / (1 + (low / np.maximum(f, 1)) ** 6)
    if high: s *= 1 / (1 + (f / high) ** 6)
    return np.fft.irfft(s, len(signal))


def smooth(signal, seconds):
    window = np.hanning(int(seconds * RATE)); return np.convolve(signal, window / window.sum(), "same")


def time(seconds): return np.arange(int(seconds * RATE)) / RATE
def noise(seconds): return random.uniform(-1, 1, int(seconds * RATE))


out = np.zeros((int(LENGTH * RATE), 2))
def put(sound, at, gain, pan=0.0):
    i = int(at * RATE); n = min(len(sound), len(out) - i)
    if sound.ndim == 1: sound = np.stack([sound * np.cos((pan + 1) * np.pi / 4), sound * np.sin((pan + 1) * np.pi / 4)], 1) * 1.414
    out[i:i + n] += sound[:n] * gain


def whoosh(seconds, up=True, low=300, high=9000):
    t = np.linspace(0, 1, int(seconds * RATE)); a, b = band(noise(seconds), low, 1500), band(noise(seconds), 2000, high); m = t if up else 1 - t
    return (a * (1 - m) + b * m) * np.sin(np.pi * t) ** 2
def key():
    t = time(0.05); return band(noise(0.05) * np.exp(-t * 700), 900, 6000) + 0.25 * np.sin(2 * np.pi * random.uniform(170, 240) * t) * np.exp(-t * 120)
def pop(a, b, seconds):
    t = time(seconds); f = a * (b / a) ** (t / seconds); return np.sin(2 * np.pi * np.cumsum(f) / RATE) * np.exp(-t * 5 / seconds) * np.minimum(1, t * 400)


# What happens on the screen, with the times of the recording.
for begin, end, count in ((2.1, 4.05, 36), (5.36, 6.66, 32)):
    for t in np.linspace(begin, end, count): put(key(), t + random.uniform(-0.01, 0.01), 0.10, random.uniform(-0.2, 0.3))
put(whoosh(0.22, up=False), 5.14, 0.12)
put(pop(420, 900, 0.10), 8.03, 0.16); put(whoosh(0.42), 8.03, 0.26, 0.3)
put(band(noise(0.55), 1400, 4200) * (0.4 + 0.6 * np.abs(np.sin(time(0.55) * 52))) * np.sin(np.pi * time(0.55) / 0.55), 9.62, 0.07)
put(pop(220, 520, 0.30), 10.8, 0.20); put(whoosh(0.35), 10.75, 0.16)
# Out through the glass.
put(pop(150, 640, 0.42), 11.80, 0.30); put(whoosh(0.7), 11.72, 0.34); put(pop(1900, 2600, 0.16), 11.86, 0.05, -0.2)
# It lights, waits, and is gone.
rumble = band(noise(1.1), 45, 320) * np.linspace(0.15, 1, int(1.1 * RATE)) ** 1.6 * (1 + 0.5 * smooth(noise(1.1), 0.02) * 6)
put(rumble, 13.12, 0.62); put(band(noise(0.5), 700, 6000) * np.exp(-time(0.5) * 9), 13.14, 0.16)
t = time(1.6); put(np.sin(2 * np.pi * np.cumsum(38 + 62 * np.exp(-t * 7)) / RATE) * np.exp(-t * 2.6), 14.0, 0.50)
rocket = load("rocket_ignite_launch_4s")[int(0.25 * RATE):]; put(rocket, 14.0, 0.26)
put(whoosh(0.75, low=120, high=7000), 16.62, 0.95, 0.35); put(band(noise(0.8), 40, 260) * np.sin(np.pi * time(0.8) / 0.8) ** 2, 16.66, 0.9, 0.3)

speech, captions = np.zeros(len(out)), []
def weight(word): return len(re.sub(r"\W", "", word)) + 1.4 + (5 if word[-1] in ".?!" else 2 if word[-1] == "," else 0)
for line in film["lines"]:
    data = load(line["file"]).mean(1); loud = np.flatnonzero(np.abs(data) > 0.045 * np.abs(data).max()); data = data[max(0, loud[0] - int(0.015 * RATE)): loud[-1] + int(0.10 * RATE)]
    data = band(data, 85) + 0.10 * band(data, 6000); edge = int(0.008 * RATE); data[:edge] *= np.linspace(0, 1, edge); data[-4 * edge:] *= np.linspace(1, 0, 4 * edge)
    data *= line.get("gain", 1) * 0.155 / np.sqrt(np.mean(data[np.abs(data) > 0.04 * np.abs(data).max()] ** 2))
    high = np.abs(data) > 0.5; data[high] = np.sign(data[high]) * (0.5 + 0.25 * np.tanh((np.abs(data[high]) - 0.5) / 0.25))
    i = int(line["at"] * RATE); speech[i:i + len(data)] += data; seconds = len(data) / RATE
    words = line["say"].split(); total = sum(map(weight, words)) - weight(words[-1]) + len(words[-1]); passed, shown = 0, []
    for word in words: shown.append([word, round((line["at"] + passed / total * (seconds - 0.1)) * FPS + 1, 1)]); passed += weight(word)
    captions.append({"words": shown, "until": round((line["at"] + seconds) * FPS + 7, 1), **({"title": True} if line.get("title") else {})})
    print(f"{line['at']:5.2f} – {line['at'] + seconds:5.2f}  {line['say']}")
for line, following in zip(captions, captions[1:]): line["until"] = line["until"] - 3 if following.get("title") else min(line["until"] + 9, following["words"][0][1] - 9)
(HERE / "../src/captions.json").write_text(json.dumps(captions, ensure_ascii=False, indent=1) + "\n")

music = load("music")[:len(out)]; music = np.pad(music, ((0, len(out) - len(music)), (0, 0)))
talking = np.clip(smooth((np.abs(speech) > 0.012).astype(float), 0.30) * 1.7, 0, 1)
# Quiet while it's only getting started, all there from the drop on, and always behind the voice.
t = np.arange(len(out)) / RATE; loudness = np.interp(t, [0, 8.4, 13.4, 13.98, 14.0, 17.6, 18.0, 19.5, 22], [0.44, 0.48, 0.54, 0.54, 0.62, 0.62, 0.56, 0.62, 0.62])
music *= (loudness * (1 - 0.40 * talking))[:, None]
if "--voice" in sys.argv: music *= 0; out *= 0
out *= (1 - 0.5 * talking)[:, None]
whole = out + music + speech[:, None]
whole *= 1.30
over = np.abs(whole).max(1); hold = np.minimum(1, 0.80 / np.maximum(over, 1e-9)); width = int(0.004 * RATE)
lowest = np.min(np.stack([np.roll(hold, k) for k in range(-width, width + 1, 24)]), 0); whole *= np.minimum(smooth(lowest, 0.006), hold)[:, None]
n = int(0.5 * RATE); whole[-n:] *= np.linspace(1, 0, n)[:, None] ** 1.5
rms = lambda x: 20 * np.log10(np.sqrt(np.mean(x ** 2)) + 1e-9)
print(f"voice {rms(speech[np.abs(speech) > 0.01]):.0f} dB, music under it {rms(music[talking > 0.9]):.0f} dB, music at the drop {rms(music[int(14 * RATE):int(16 * RATE)]):.0f} dB")
with wave.open(sys.argv[1], "wb") as file:
    file.setnchannels(2); file.setsampwidth(2); file.setframerate(RATE); file.writeframes((np.clip(whole, -1, 1) * 32767).astype("<i2").tobytes())
