"""One-pass, bounded-memory analysis of the first audio stream in a local file."""

import math
import subprocess
import threading
import time
from dataclasses import dataclass

import numpy as np
from numpy.lib.stride_tricks import sliding_window_view

VERSION = 1
RATE = 12000
BLOCK = RATE * 16
HOP = RATE // 100
NOTES = ("C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B")
# Emphasize the tonic, third and fifth, with smaller weights for scale notes.
PROFILES = np.array(
    [
        np.roll(template, root)
        for template in (
            [6, 0, 2, 0, 4, 2, 0, 5, 0, 2, 0, 1],
            [6, 0, 2, 4, 0, 2, 0, 5, 2, 0, 1, 1],
        )
        for root in range(12)
    ],
    dtype=float,
)
PROFILES -= PROFILES.mean(axis=1, keepdims=True)
PROFILES /= np.linalg.norm(PROFILES, axis=1, keepdims=True)


@dataclass(frozen=True)
class Features:
    bpm: float | None
    energy: float
    loudness_db: float
    musical_key: str | None
    centroid_hz: float
    flatness: float
    bass: float
    dynamics_db: float
    pulse: float


def musical_key(chroma):
    # Don't label silence, single tones or a nearly uniform spectrum as a key.
    if np.count_nonzero(chroma > chroma.max() * 0.1) < 3:
        return None
    centered = chroma - chroma.mean()
    length = np.linalg.norm(centered)
    if length < 0.12 * chroma.sum():
        return None
    scores = PROFILES @ (centered / length)
    best = int(scores.argmax())
    if scores[best] < 0.55 or scores[best] - np.partition(scores, -2)[-2] < 0.025:
        return None
    return NOTES[best % 12] + (" major" if best < 12 else " minor")


def pitch_classes(samples):
    # Pool spectral peaks over octaves, interpolating between FFT bins.
    n = 4096
    if len(samples) < n:
        return np.zeros(12)
    frames = sliding_window_view(samples, n)[:: n // 2]
    mag = abs(np.fft.rfft(frames * np.hanning(n), axis=1))[:, :730]
    mid = mag[:, 1:-1]
    row, col = np.where(
        (mid > mag[:, :-2])
        & (mid >= mag[:, 2:])
        & (mid > mag.max(axis=1, keepdims=True) * 0.06)
    )
    col += 1
    a, b, c = mag[row, col - 1], mag[row, col], mag[row, col + 1]
    freq = (col + 0.5 * (a - c) / (a - 2 * b + c)) * RATE / n
    use = (freq >= 55) & (freq <= 2000)
    pitch = np.rint(69 + 12 * np.log2(freq[use] / 440)).astype(int)
    return np.bincount(pitch % 12, weights=np.sqrt(b[use]), minlength=12)


def rhythm(spectrum):
    # Positive spectral flux across 100 frames/s. Local centering rejects
    # slow volume changes. Accumulate unnormalized correlations across blocks.
    bands = np.add.reduceat(spectrum, [0, 5, 12, 25, 50, 100, 170], axis=1)
    flux = np.maximum(0, np.diff(np.log1p(1000 * bands), axis=0)).sum(axis=1)
    if len(flux) < 300 or flux.max() < 1.0:
        return np.zeros(224)
    flux = np.maximum(0, flux - np.convolve(flux, np.ones(17) / 17, mode="same"))
    flux = np.convolve(flux, [0.12, 0.22, 0.32, 0.22, 0.12], mode="same")
    flux -= flux.mean()
    return np.correlate(flux, flux, "full")[len(flux) - 1 : len(flux) + 223]


def tempo(correlation):
    if correlation[0] < 1e-5:
        return None, 0.0
    corr = correlation / correlation[0]
    lags = np.arange(30, 110)
    score = corr[lags] + 0.35 * corr[2 * lags]
    # Prefer the fundamental over double-period peaks at close scores.
    peaks = (corr[lags] >= corr[lags - 1]) & (corr[lags] > corr[lags + 1])
    if not peaks.any():
        return None, 0.0
    score[~peaks] = -np.inf
    lag = lags[np.argmax(score * (1 - 0.0035 * (lags - 30)))]
    left, center, right = corr[lag - 1 : lag + 2]
    if center < 0.12:
        return None, 0.0
    offset = 0.5 * (left - right) / (left - 2 * center + right)
    return round(float(6000 / (lag + offset)), 1), float(center)


def summarize(blocks):
    samples = power = frames = 0
    bass = brightness = flatness = 0.0
    levels = np.zeros(101)
    chroma = np.zeros(12)
    corr = np.zeros(224)
    window = np.hanning(512).astype(np.float32)
    frequencies = np.fft.rfftfreq(512, 1 / RATE)
    for block in blocks:
        if not np.isfinite(block).all() or np.max(np.abs(block), initial=0) > 100:
            raise ValueError("Invalid PCM samples")
        samples += len(block)
        power += np.square(block).sum(dtype=np.float64)
        if len(block) < 512 or not block.any():
            continue
        pcm = sliding_window_view(block, 512)[::HOP]
        level = 10 * np.log10(1e-10 + np.mean(pcm**2, axis=1))
        active = level > -65
        if not active.any():
            continue
        levels += np.histogram(level[active], bins=101, range=(-100.5, 0.5))[0]
        spectrum = np.abs(np.fft.rfft(pcm * window, axis=1)) / 256
        corr += rhythm(spectrum)
        chroma += pitch_classes(block)
        # A transient exactly on the Hann window boundary can be zeroed out.
        mag = np.maximum(spectrum[active, 1:], 1e-12)
        means = mag.mean(axis=1)
        frames += len(means)
        flatness += (np.exp(np.log(mag).mean(axis=1)) / means).sum()
        brightness += (
            (mag * frequencies[1:]).sum(axis=1) / (means * mag.shape[1])
        ).sum()
        squared = mag**2
        bass += (squared[:, :8].sum(axis=1) / squared.sum(axis=1)).sum()
    if not samples:
        raise ValueError("Decoder returned no audio")
    loudness = 10 * math.log10(max(1e-10, power / samples))
    bpm, pulse = tempo(corr)
    low, high = np.searchsorted(levels.cumsum(), levels.sum() * np.array([0.1, 0.9]))
    frames = max(1, frames)
    brightness /= frames
    # A relative intensity, separate from the measured RMS level.
    energy = (
        0.55 * np.clip((loudness + 45) / 36, 0, 1)
        + 0.2 * min(brightness / 2600, 1)
        + 0.15 * min(pulse * 2, 1)
        + 0.1 * min((bpm or 0) / 170, 1)
    )
    return Features(
        bpm,
        round(float(energy), 4),
        round(loudness, 2),
        musical_key(chroma),
        round(float(brightness), 1),
        round(float(flatness / frames), 4),
        round(float(bass / frames), 4),
        int(high - low),
        round(pulse, 4),
    )


def analyze(path, stopping):
    command = [
        "ffmpeg",
        "-nostdin",
        "-v",
        "error",
        "-threads",
        "1",
        "-protocol_whitelist",
        "file",
        "-i",
        str(path),
        "-map",
        "0:a:0",
        "-vn",
        "-ac",
        "1",
        "-ar",
        str(RATE),
        "-f",
        "f32le",
        "pipe:1",
    ]
    with subprocess.Popen(
        command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL
    ) as proc:
        # A disconnected mount can leave the pipe read blocked indefinitely.
        # Limit idle time between chunks, not total time for a long recording.
        finished = threading.Event()
        last_read = time.monotonic()

        def watch_decoder():
            while not finished.wait(0.5):
                if stopping() or time.monotonic() - last_read > 60:
                    proc.kill()
                    return

        def blocks():
            nonlocal last_read
            while not stopping():
                chunk = proc.stdout.read(BLOCK * 4)
                if not chunk:
                    break
                last_read = time.monotonic()
                yield np.frombuffer(chunk, dtype="<f4")
            if stopping():
                raise InterruptedError()
            if proc.wait():
                raise ValueError("Audio decoding failed")

        watchdog = threading.Thread(target=watch_decoder, daemon=True)
        watchdog.start()
        try:
            return summarize(blocks())
        finally:
            finished.set()
            if proc.poll() is None:
                proc.kill()
            watchdog.join()
