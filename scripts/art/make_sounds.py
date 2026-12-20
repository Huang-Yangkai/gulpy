#!/usr/bin/env python3
"""Makes the pet's sound effects.

  Sources/DesktopPet/Resources/Sounds/{squish,lift,land,happy,sleep}.wav

They are synthesised here rather than taken from the system sounds, so that they belong to the
same soft, jelly-like character as the pet and do not depend on whatever sounds a given macOS
version ships. Each one is a sum of a few sine tones with gliding pitch and a little filtered
noise; nothing is recorded, so there are no rights to worry about.

Requires python3 only (the `wave` module is part of it). Run from anywhere:
  python3 scripts/art/make_sounds.py
"""
import math
import os
import random
import struct

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
RATE = 44100
# How loud a sound is at its peak. The app's volume setting scales this down further.
PEAK = 0.6


def samples(duration):
    return [0.0] * int(RATE * duration)


def add(sound, start, tone):
    """Lays `tone` (a list of values) into `sound` at `start` seconds."""
    offset = int(start * RATE)
    for index, value in enumerate(tone):
        if offset + index < len(sound):
            sound[offset + index] += value


def envelope(length, attack=0.004, decay=None, release=0.02):
    """Fades in over `attack` seconds, then decays exponentially (time constant `decay`) or holds,
    and always fades the last `release` seconds out so that nothing clicks."""
    result = []
    for index in range(length):
        time = index / RATE
        value = min(time / attack, 1.0) if attack > 0 else 1.0
        if decay is not None:
            value *= math.exp(-time / decay)
        remaining = (length - index) / RATE
        if remaining < release:
            value *= remaining / release
        result.append(value)
    return result


def tone(duration, start_frequency, end_frequency=None, amplitude=1.0, harmonics=(1.0,),
         vibrato=0.0, vibrato_rate=0.0, attack=0.004, decay=None, phase=0.0):
    """A tone whose pitch glides from `start_frequency` to `end_frequency` (exponentially, which
    is how pitched things move) and can tremble. `harmonics` are the strengths of the overtones."""
    if end_frequency is None:
        end_frequency = start_frequency
    length = int(RATE * duration)
    shape = envelope(length, attack, decay)
    result = []
    angle = phase
    for index in range(length):
        time = index / RATE
        progress = time / duration
        frequency = start_frequency * (end_frequency / start_frequency) ** progress
        if vibrato:
            frequency *= 1 + vibrato * math.sin(2 * math.pi * vibrato_rate * time)
        angle += 2 * math.pi * frequency / RATE
        value = sum(strength * math.sin(angle * order) for order, strength in enumerate(harmonics, 1))
        result.append(amplitude * value / sum(harmonics) * shape[index])
    return result


def breath(duration, cutoff_start, cutoff_end, amplitude=1.0, decay=None, attack=0.004, seed=1):
    """Noise through a low-pass filter whose cutoff slides down: a soft puff of air."""
    rng = random.Random(seed)
    length = int(RATE * duration)
    shape = envelope(length, attack, decay)
    result = []
    state = 0.0
    for index in range(length):
        progress = index / length
        cutoff = cutoff_start * (cutoff_end / cutoff_start) ** progress
        state += (cutoff / RATE) * (rng.uniform(-1, 1) - state)
        result.append(amplitude * state * 2.2 * shape[index])
    return result


def finish(sound):
    """Scales to the usual peak and returns the bytes of a 16-bit mono WAV file."""
    peak = max(abs(value) for value in sound) or 1.0
    values = [int(max(-1, min(1, value / peak * PEAK)) * 32767) for value in sound]
    # The WAV header by hand: 16-bit PCM, one channel.
    data = struct.pack("<%dh" % len(values), *values)
    header = b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, RATE, RATE * 2, 2, 16) + b"data" + struct.pack("<I", len(data))
    return header + data


def squish():
    """A finger pushed into something soft and wet: a puff and a low blip."""
    sound = samples(0.13)
    add(sound, 0.0, breath(0.06, 2600, 500, amplitude=0.55, decay=0.016))
    add(sound, 0.0, tone(0.11, 340, 150, amplitude=0.7, harmonics=(1.0, 0.35), attack=0.003, decay=0.035))
    return sound


def lift():
    """Picked up: a small, light "bloop" rising in pitch, with a bubble in it."""
    sound = samples(0.19)
    add(sound, 0.0, tone(0.15, 230, 470, amplitude=0.8, harmonics=(1.0, 0.22), attack=0.008, decay=0.07))
    add(sound, 0.05, tone(0.06, 620, 1250, amplitude=0.2, attack=0.004, decay=0.02))
    return sound


def land():
    """Set down: a soft thump, then the body springing back once."""
    sound = samples(0.34)
    add(sound, 0.0, tone(0.13, 125, 62, amplitude=0.85, harmonics=(1.0, 0.25), attack=0.003, decay=0.045))
    add(sound, 0.012, breath(0.05, 1500, 300, amplitude=0.25, decay=0.014))
    add(sound, 0.025, tone(0.28, 300, 195, amplitude=0.4, harmonics=(1.0, 0.3), vibrato=0.035, vibrato_rate=17, attack=0.006, decay=0.085))
    return sound


def happy():
    """Fed, played with or groomed: three bright notes going up, and a sparkle on top."""
    sound = samples(0.6)
    notes = [(0.0, 880.0, 0.9), (0.09, 1108.73, 0.85), (0.18, 1318.51, 0.8), (0.29, 1760.0, 0.35)]
    for start, frequency, strength in notes:
        add(sound, start, tone(0.3, frequency, amplitude=strength, harmonics=(1.0, 0.32, 0.1), attack=0.005, decay=0.1))
    return sound


def sleep():
    """Put to sleep: a long, soft yawn going down, with breath in it."""
    sound = samples(0.68)
    add(sound, 0.0, tone(0.62, 520, 245, amplitude=0.75, harmonics=(1.0, 0.18), vibrato=0.02, vibrato_rate=5.5, attack=0.08, decay=None))
    add(sound, 0.0, breath(0.62, 1300, 500, amplitude=0.16, attack=0.09))
    # The tail is faded by hand: a long release rather than the usual short one.
    length = len(sound)
    for index in range(length):
        remaining = (length - index) / RATE
        if remaining < 0.2:
            sound[index] *= remaining / 0.2
    return sound


SOUNDS = {"squish": squish, "lift": lift, "land": land, "happy": happy, "sleep": sleep}


def build():
    directory = os.path.join(ROOT, "Sources/DesktopPet/Resources/Sounds")
    os.makedirs(directory, exist_ok=True)
    for name, make in SOUNDS.items():
        path = os.path.join(directory, name + ".wav")
        with open(path, "wb") as handle:
            handle.write(finish(make()))
        print("wrote", os.path.relpath(path, ROOT))


if __name__ == "__main__":
    build()
