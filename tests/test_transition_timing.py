import numpy as np
from apps.server.transition_timing import edge_timing


def pulse_train(offset, rate=4000, duration=12):
    # Diagnostic impulses in synthetic PCM, no music or external files.
    x = np.zeros(rate * duration, dtype=np.int16)
    for t in np.arange(offset, duration - .06, .5):
        start = int(t * rate)
        x[start:start + int(.035 * rate)] = 18000
    return x


def test_measured_grid_phase_relative_to_edges():
    a = edge_timing(pulse_train(.04), 4000, "outro", 120)
    b = edge_timing(pulse_train(.25), 4000, "intro", 120)
    assert a["beat"] and b["beat"]
    assert abs(a["beat"]["period"] - .5) < .008
    assert abs(b["beat"]["period"] - .5) < .008
    assert abs((b["beat"]["phase"] - a["beat"]["phase"]) % .5 - .21) < .06


def test_silence_and_nonrhythmic_fallback():
    rate = 4000
    a = pulse_train(.04)
    a[:rate * 2] = 0
    a[-rate * 3:] = 0
    assert 1.8 < edge_timing(a, rate, "intro", None)["quiet"] < 2.2
    assert 2.8 < edge_timing(a, rate, "outro", None)["quiet"] < 3.6
    constant = np.full(rate * 12, 1000, dtype=np.int16)
    assert edge_timing(constant, rate, "intro", 120)["beat"] is None
    assert edge_timing(np.zeros(rate * 12), rate, "outro", 120) == {"quiet": 0.0, "beat": None}
