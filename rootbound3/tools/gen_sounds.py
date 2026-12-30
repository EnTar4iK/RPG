#!/usr/bin/env python3
"""Синтезирует звуковые эффекты проекта в assets/sfx. Только стандартная библиотека.

Запуск из корня: python3 tools/gen_sounds.py
"""
import math
import random
import struct
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RATE = 22050


def tone(duration, start, end, shape="sine", volume=0.6, decay=4.0):
    """Тон с плавным изменением высоты от start до end (Гц) и затуханием."""
    result = []
    phase = 0.0
    total = int(RATE * duration)
    for i in range(total):
        k = i / total
        phase += (start + (end - start) * k) / RATE
        x = phase % 1.0
        if shape == "square":
            v = 1.0 if x < 0.5 else -1.0
        elif shape == "triangle":
            v = 4.0 * abs(x - 0.5) - 1.0
        else:
            v = math.sin(x * math.tau)
        attack = min(1.0, i / (RATE * 0.004))
        result.append(v * volume * attack * math.exp(-decay * k) * (1.0 - k))
    return result


def noise(duration, volume=0.6, smooth=0.5, decay=4.0, seed=1):
    """Шум; чем больше smooth, тем глуше звук."""
    rng = random.Random(seed)
    result = []
    last = 0.0
    total = int(RATE * duration)
    for i in range(total):
        k = i / total
        last = last * smooth + rng.uniform(-1.0, 1.0) * (1.0 - smooth)
        attack = min(1.0, i / (RATE * 0.003))
        gain = 1.0 + smooth * 2.0
        result.append(last * gain * volume * attack * math.exp(-decay * k) * (1.0 - k))
    return result


def mix(*tracks):
    result = [0.0] * max(len(t) for t in tracks)
    for track in tracks:
        for i, v in enumerate(track):
            result[i] += v
    return result


def chain(*parts):
    return [v for part in parts for v in part]


SOUNDS = {
    "swing": noise(0.13, 0.35, 0.55, 2.0),
    "hit": mix(noise(0.09, 0.5, 0.6, 5.0, 2), tone(0.09, 180, 90, "square", 0.25)),
    "break": mix(noise(0.25, 0.6, 0.75, 3.0, 3), tone(0.18, 120, 50, "triangle", 0.4)),
    "hurt": mix(tone(0.22, 330, 110, "square", 0.3, 2.0), noise(0.1, 0.3, 0.3, 4.0, 4)),
    "shoot": mix(tone(0.12, 500, 180, "triangle", 0.4), noise(0.1, 0.25, 0.2, 4.0, 5)),
    "cast": mix(tone(0.3, 500, 1200, "sine", 0.35, 2.0), tone(0.3, 750, 1810, "sine", 0.2, 2.0)),
    "block": mix(tone(0.16, 900, 860, "square", 0.22, 5.0), tone(0.16, 1350, 1300, "sine", 0.25, 5.0)),
    "pickup": chain(tone(0.05, 660, 660, "sine", 0.35, 1.0), tone(0.09, 990, 990, "sine", 0.35, 2.0)),
    "craft": chain(mix(tone(0.08, 700, 660, "square", 0.2), noise(0.08, 0.3, 0.2, 5.0, 6)),
                   mix(tone(0.14, 940, 900, "square", 0.2), noise(0.1, 0.3, 0.2, 5.0, 7))),
    "place": mix(noise(0.1, 0.45, 0.85, 3.0, 8), tone(0.1, 140, 100, "sine", 0.4)),
    "eat": chain(noise(0.07, 0.4, 0.6, 2.0, 9), [0.0] * 900, noise(0.08, 0.4, 0.7, 2.0, 10)),
    "levelup": chain(tone(0.1, 523, 523, "triangle", 0.45, 1.0), tone(0.1, 659, 659, "triangle", 0.45, 1.0),
                     tone(0.1, 784, 784, "triangle", 0.45, 1.0), tone(0.35, 1046, 1046, "triangle", 0.45, 2.0)),
    "roar": mix(tone(1.1, 110, 45, "square", 0.3, 1.5), tone(1.1, 83, 38, "square", 0.25, 1.5),
                noise(1.1, 0.4, 0.9, 1.5, 11)),
    "slam": mix(tone(0.4, 90, 32, "sine", 0.7, 2.0), noise(0.3, 0.5, 0.85, 4.0, 12)),
    "down": chain(tone(0.18, 392, 370, "triangle", 0.4, 1.0), tone(0.18, 294, 277, "triangle", 0.4, 1.0),
                  tone(0.4, 196, 150, "triangle", 0.4, 2.0)),
}


def main():
    folder = ROOT / "assets" / "sfx"
    folder.mkdir(parents=True, exist_ok=True)
    for name, samples in SOUNDS.items():
        with wave.open(str(folder / f"{name}.wav"), "wb") as out:
            out.setnchannels(1)
            out.setsampwidth(2)
            out.setframerate(RATE)
            out.writeframes(b"".join(struct.pack("<h", int(max(-1.0, min(1.0, v)) * 32000)) for v in samples))
    print(f"звуков: {len(SOUNDS)}")


if __name__ == "__main__":
    main()
