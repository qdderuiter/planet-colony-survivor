"""Generates the game's CC0 ambient and footstep sounds (synthesised, no samples).
Run: python3 tools/audio/make_sounds.py  -> writes 16-bit mono WAVs into assets/audio/."""
import wave, os
import numpy as np

SR = 22050
OUT = os.path.join(os.path.dirname(__file__), "..", "..", "assets", "audio")
rng = np.random.default_rng(7)


def lowpass(x, k):
    # one-pole low-pass, k in 0..1 (higher = brighter)
    y = np.zeros_like(x)
    a = 0.0
    for i, v in enumerate(x):
        a += k * (v - a)
        y[i] = a
    return y


def loopable(x, fade):
    # crossfade the tail into the head so the clip loops without a click
    n = int(fade * SR)
    t = np.linspace(0, 1, n)
    head = x[:n] * t + x[-n:] * (1 - t)
    return np.concatenate([head, x[n:-n]])


def save(name, x, peak=0.8):
    x = x / (np.max(np.abs(x)) + 1e-9) * peak
    with wave.open(os.path.join(OUT, name + ".wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes((x * 32767).astype(np.int16).tobytes())


def noise(sec):
    return rng.standard_normal(int(sec * SR))


def wind():
    n = noise(14)
    base = lowpass(n, 0.04)
    t = np.arange(len(n)) / SR
    gust = 0.55 + 0.45 * np.sin(2 * np.pi * t / 7.0) * np.sin(2 * np.pi * t / 3.1 + 1.0)
    return loopable(base * gust, 2.0)


def water():
    n = noise(10)
    base = lowpass(n, 0.18) - lowpass(n, 0.02)
    t = np.arange(len(n)) / SR
    lap = 0.6 + 0.4 * np.sin(2 * np.pi * t / 5.0)
    return loopable(base * lap, 1.5)


def chirp(f0, f1, dur, vib=0.0):
    t = np.arange(int(dur * SR)) / SR
    f = np.linspace(f0, f1, len(t)) + vib * np.sin(2 * np.pi * 30 * t)
    env = np.sin(np.pi * t / dur) ** 2
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * env


def bird(k):
    parts = []
    for i in range(3 + k):
        f = 2400 + 600 * ((i * 7 + k * 3) % 5)
        parts.append(chirp(f, f * (1.15 if i % 2 else 0.8), 0.09, vib=120))
        parts.append(np.zeros(int(0.05 * SR)))
    return np.concatenate(parts)


def insects():
    t = np.arange(int(4 * SR)) / SR
    x = np.sin(2 * np.pi * 4300 * t) * (0.5 + 0.5 * np.sin(2 * np.pi * 38 * t)) ** 3
    x *= 0.5 + 0.5 * np.sin(2 * np.pi * t / 2.0)
    return loopable(x, 0.5)


def rain():
    # a soft hiss with single droplets ticking on top
    n = noise(8)
    x = (lowpass(n, 0.35) - lowpass(n, 0.05)) * 0.35
    drop = chirp(2600, 1400, 0.018)
    for start in rng.integers(0, len(x) - len(drop), 260):
        x[start:start + len(drop)] += drop * rng.uniform(0.15, 0.7)
    return loopable(x, 1.0)


def step(bright, thump, dur=0.16):
    n = noise(dur)
    t = np.arange(len(n)) / SR
    body = lowpass(n, bright) * np.exp(-t * 28)
    low = np.sin(2 * np.pi * 90 * t) * np.exp(-t * 35) * thump
    return body + low


os.makedirs(OUT, exist_ok=True)
save("wind", wind(), 0.7)
save("water", water(), 0.7)
save("insects", insects(), 0.35)
for k in range(3):
    save("bird_%d" % k, bird(k), 0.5)
# footsteps: dust (red plains), grass (jungle), rock (highlands), sand/shallows (shore)
for name, b, th in [("dust", 0.25, 0.4), ("grass", 0.45, 0.15), ("rock", 0.8, 0.5), ("sand", 0.15, 0.3)]:
    for v in range(3):
        save("step_%s_%d" % (name, v), step(b * (0.9 + 0.1 * v), th))
save("rain", rain(), 0.5)  # last, so the clips above keep their random numbers

# Extended adaptive ambience loops (#216): dedicated RNG so existing WAV bytes stay deterministic.
rng_ext = np.random.default_rng(11)


def birds_loop():
    sec = 9.0
    x = lowpass(rng_ext.standard_normal(int(sec * SR)), 0.06) * 0.015
    spots = [(0.6, 0), (2.4, 1), (4.5, 2), (6.7, 0)]
    for offset, variant in spots:
        call = bird(variant) * (0.65 + 0.1 * variant)
        start = int(offset * SR)
        end = min(start + len(call), len(x))
        x[start:end] += call[: end - start]
    return loopable(x, 1.0)


def crickets_loop():
    sec = 6.0
    t = np.arange(int(sec * SR)) / SR
    pulse_a = np.maximum(0.0, np.sin(2 * np.pi * 16.0 * t)) ** 4 * (0.5 + 0.5 * np.sin(2 * np.pi * t / 2.5))
    pulse_b = np.maximum(0.0, np.sin(2 * np.pi * 14.5 * t + 1.3)) ** 4 * (0.5 + 0.5 * np.cos(2 * np.pi * t / 3.0))
    voice_a = np.sin(2 * np.pi * 4120.0 * t) * pulse_a
    voice_b = np.sin(2 * np.pi * 4360.0 * t) * pulse_b * 0.75
    return loopable(voice_a + voice_b, 0.75)


def storm_loop():
    sec = 10.0
    n = rng_ext.standard_normal(int(sec * SR))
    t = np.arange(len(n)) / SR
    gust = lowpass(n, 0.07) * (0.55 + 0.45 * np.sin(2 * np.pi * t / 4.2))
    rumble_noise = lowpass(lowpass(n, 0.012), 0.012)
    thunder_env = np.exp(-((t - 3.2) ** 2) / 0.9) + 0.75 * np.exp(-((t - 7.4) ** 2) / 1.3)
    sub = (np.sin(2 * np.pi * 58.0 * t) * 0.4 + rumble_noise * 1.8) * (0.25 + 0.95 * thunder_env)
    return loopable(gust * 0.45 + sub, 1.5)


save("birds", birds_loop(), 0.5)
save("crickets", crickets_loop(), 0.35)
save("storm", storm_loop(), 0.75)
