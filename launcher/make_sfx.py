"""Synthesizes the ZarpetP3R UI sounds into utils/sfx/*.wav.

Everything is generated from oscillators, noise and envelopes; no samples.
Run: python launcher/make_sfx.py   (needs numpy)
"""
import os
import wave

import numpy as np

SR = 44100
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'utils', 'sfx')
rng = np.random.default_rng(5)


def t(sec):
    return np.arange(int(SR * sec)) / SR


def env(n, attack=0.002, decay=0.1, shape=4.0):
    x = np.arange(n) / SR
    a = np.clip(x / max(attack, 1e-6), 0, 1)
    d = np.exp(-np.maximum(x - attack, 0) * shape / max(decay, 1e-6))
    return a * d


def sweep(f0, f1, sec, wave_fn=np.sin, curve='exp'):
    x = t(sec)
    if curve == 'exp':
        f = f0 * (f1 / f0) ** (x / sec)
    else:
        f = f0 + (f1 - f0) * x / sec
    phase = 2 * np.pi * np.cumsum(f) / SR
    return wave_fn(phase)


def square(phase):
    return np.tanh(4 * np.sin(phase))


def saw(phase):
    return 2 * ((phase / (2 * np.pi)) % 1.0) - 1


def tone(freq, sec, fn=np.sin):
    return fn(2 * np.pi * freq * t(sec))


def noise(sec):
    return rng.uniform(-1, 1, int(SR * sec))


def lowpass(x, cutoff):
    # one-pole low-pass
    a = np.exp(-2 * np.pi * cutoff / SR)
    y = np.zeros_like(x)
    acc = 0.0
    for i, v in enumerate(x):
        acc = (1 - a) * v + a * acc
        y[i] = acc
    return y


def highpass(x, cutoff):
    return x - lowpass(x, cutoff)


def pad(x, sec):
    n = int(SR * sec)
    return np.pad(x, (0, max(0, n - len(x))))[:max(n, len(x))]


def mix(*parts):
    n = max(len(p) for p in parts)
    out = np.zeros(n)
    for p in parts:
        out[:len(p)] += p
    return out


def delay(x, sec, gain):
    n = int(SR * sec)
    y = np.concatenate([x, np.zeros(n)])
    y[n:] += x * gain
    return y


def finish(x, peak=0.8, fade=0.004):
    x = x - np.mean(x)
    m = np.max(np.abs(x)) or 1.0
    x = x / m * peak
    f = int(SR * fade)
    if f and len(x) > f:
        x[-f:] *= np.linspace(1, 0, f)
    return x


def save(name, x):
    os.makedirs(OUT, exist_ok=True)
    data = (np.clip(x, -1, 1) * 32767).astype('<i2')
    with wave.open(os.path.join(OUT, name + '.wav'), 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(data.tobytes())
    print(f'{name}.wav  {len(x) / SR * 1000:.0f} ms')


# click: snappy tick for buttons
def click():
    s = 0.05
    body = sweep(2600, 1500, s, square) * env(int(SR * s), 0.0005, 0.03, 5)
    snap = highpass(noise(0.012), 3000) * env(int(SR * 0.012), 0.0003, 0.008, 4)
    return finish(mix(body * 0.6, snap * 0.5), 0.55)


# nav: rising swoosh with a blip, for the main menu
def nav():
    s = 0.12
    n = int(SR * s)
    air = highpass(lowpass(noise(s), 6000), 900) * env(n, 0.03, 0.09, 3)
    blip = sweep(700, 1700, s, square) * env(n, 0.002, 0.07, 4)
    return finish(mix(air * 0.7, blip * 0.45), 0.6)


# open: dark whoosh for overlays
def open_():
    s = 0.22
    n = int(SR * s)
    w = lowpass(noise(s), 2500) * np.sin(np.linspace(0, np.pi, n)) ** 2
    thump = sweep(180, 60, 0.12) * env(int(SR * 0.12), 0.001, 0.1, 4)
    return finish(mix(w, thump * 0.8), 0.6)


# ok: bright stab arpeggio for "ГОТОВО!"
def ok():
    notes = [523.25, 659.25, 783.99, 1046.5, 1318.5]
    parts = []
    for i, f in enumerate(notes):
        start = int(SR * 0.045 * i)
        s = 0.42 - 0.045 * i
        v = (tone(f, s, square) * 0.5 + tone(f * 2.001, s) * 0.3) * env(int(SR * s), 0.002, 0.25, 4)
        parts.append(np.concatenate([np.zeros(start), v]))
    hit = highpass(noise(0.05), 2000) * env(int(SR * 0.05), 0.0005, 0.03, 4)
    x = mix(*parts, hit * 0.6)
    x = delay(x, 0.11, 0.3)
    return finish(x, 0.7)


# fail: descending detuned buzz
def fail():
    s = 0.38
    n = int(SR * s)
    a = sweep(320, 110, s, saw) + sweep(330, 113, s, saw)
    a = lowpass(a, 1800) * env(n, 0.003, 0.3, 3)
    hit = lowpass(noise(0.06), 1200) * env(int(SR * 0.06), 0.001, 0.05, 4)
    return finish(mix(a, hit * 0.8), 0.65)


# alert: two urgent pulses (watchdog / attention)
def alert():
    one = (tone(880, 0.09, square) * 0.6 + tone(1320, 0.09) * 0.3) * env(int(SR * 0.09), 0.002, 0.07, 3)
    two = (tone(988, 0.14, square) * 0.6 + tone(1480, 0.14) * 0.3) * env(int(SR * 0.14), 0.002, 0.12, 3)
    return finish(np.concatenate([one, np.zeros(int(SR * 0.04)), two]), 0.6)


# tick: tiny blip for rows appearing on the results screen
def tick():
    s = 0.035
    return finish(tone(1900, s, square) * env(int(SR * s), 0.0005, 0.02, 5), 0.4)


# rank: heavy slam for the rank letter
def rank():
    s = 0.9
    kick = sweep(150, 38, 0.35) * env(int(SR * 0.35), 0.001, 0.3, 3)
    crash = highpass(noise(0.6), 3500) * env(int(SR * 0.6), 0.001, 0.45, 4)
    chord = sum(tone(f, s, square) * 0.25 for f in (261.63, 392.0, 523.25, 659.25)) * env(int(SR * s), 0.004, 0.7, 3)
    x = mix(kick * 1.2, crash * 0.35, lowpass(chord, 4000) * 0.6)
    x = delay(x, 0.16, 0.25)
    return finish(np.tanh(x * 1.5), 0.75)


for name, fn in [('click', click), ('nav', nav), ('open', open_), ('ok', ok), ('fail', fail),
                 ('alert', alert), ('tick', tick), ('rank', rank)]:
    save(name, fn())
