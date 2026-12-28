"""Small, local edge measurements for playback joins; never return audio."""
import math

import numpy as np


def edge_timing(samples, rate, edge, bpm):
    """Measure quiet edge and confident beat phase in a bounded PCM window.

    Phase is relative to the first sample (intro) or final sample (outro).
    No tempo stretching or inference from BPM alone. A false/weak grid is
    rejected instead of forcing an arbitrary start time.
    """
    hop = round(rate / 100)
    count = len(samples) // hop
    if count < 10:
        return {"quiet": 0.0, "beat": None}
    frames = np.asarray(samples[:count * hop], dtype=np.float64).reshape(count, hop) / 32768
    power = np.mean(frames * frames, axis=1)
    rms = np.sqrt(power)
    # A quiet edge must remain substantially below the recording's own level,
    # and below a conservative absolute level. Never call a whole quiet song
    # silence, and leave the actual samples untouched.
    peak = float(np.percentile(rms, 98))
    quiet = 0.0
    if peak >= .012:
        threshold = min(.012, max(.0018, peak * .045))
        active = rms > threshold
        # Reject isolated spikes: require >= 3 audible bins in 5.
        stable = np.convolve(active.astype(int), np.ones(5, dtype=int), mode="same") >= 3
        hits = np.flatnonzero(stable)
        if hits.size:
            bins = int(hits[0]) if edge == "intro" else count - 1 - int(hits[-1])
            quiet = min(4.0, max(0.0, (bins - 2) * hop / rate))
    beat = None
    if bpm is not None and math.isfinite(bpm) and 55 <= bpm <= 200:
        expected = 60 / bpm
        # The first/last eight seconds are sufficient for a reliable local grid.
        n = min(count, round(8 * rate / hop))
        segment = power[:n] if edge == "intro" else power[-n:]
        flux = np.maximum(0, np.diff(np.log1p(5000 * segment), prepend=np.log1p(5000 * segment[0])))
        strongest = float(flux.max())
        indices = np.flatnonzero(
            (flux[1:-1] >= max(.2, strongest * .18))
            & (flux[1:-1] >= flux[:-2])
            & (flux[1:-1] > flux[2:])
        ) + 1
        if strongest >= .2 and indices.size >= 4:
            # Account for the <10 ms remainder discarded by binning.
            origin = 0 if edge == "intro" else ((count - n) * hop - len(samples)) / rate
            times = origin + (indices + .5) * hop / rate
            weights = flux[indices]
            weight = float(weights.sum())
            if times[-1] - times[0] >= 3 * expected and strongest <= .38 * weight:
                best = None
                for step in range(-6, 7):
                    period = expected * (1 + step * .0025)
                    angle = 2 * np.pi * times / period
                    x, y = float(np.dot(weights, np.cos(angle))), float(np.dot(weights, np.sin(angle)))
                    confidence = math.hypot(x, y) / weight
                    if best is None or confidence > best["confidence"]:
                        best = {"period": period, "phase": (math.atan2(y, x) / (2 * math.pi) % 1) * period,
                                "confidence": confidence}
                if best and best["confidence"] >= .75:
                    beat = {k: round(v, 6) for k, v in best.items()}
    return {"quiet": round(quiet, 3), "beat": beat}
