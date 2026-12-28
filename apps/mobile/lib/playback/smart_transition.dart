import 'dart:math' as math;

import '../data/models.dart';
import '../data/transitions.dart';

/// The native planner uses the same conservative rules as the web planner.
/// Initial timing is based on the catalogue; measured edge timing can refine it
/// separately, without changing tempo or decoding audio on the playback thread.
Duration smartOverlap(Song outgoing, Song incoming, {
  SmartPreferences preferences = const SmartPreferences(),
}) {
  final cap = preferences.maxSeconds.clamp(1, 10);
  if (outgoing.id == incoming.id) return Duration.zero;
  if (!_analysed(outgoing) || !_analysed(incoming)) {
    return const Duration(seconds: 1);
  }
  final a = outgoing.tempo!, b = incoming.tempo!;
  final tempoDelta = (a - b).abs() / math.min(a, b);
  final energyDelta = (outgoing.energy! - incoming.energy!).abs();
  final levelDelta = (outgoing.loudnessDb! - incoming.loudnessDb!).abs();
  final harmony = _distance(outgoing.key, incoming.key);
  if (tempoDelta > .075 || energyDelta > .35 || levelDelta > 12 ||
      (harmony != null && harmony >= 4)) {
    return const Duration(milliseconds: 650);
  }
  int beats = 2;
  if (tempoDelta <= .045 && energyDelta <= .25 && levelDelta <= 8 &&
      (harmony == null || harmony <= 2)) {
    beats = 4;
  }
  if (tempoDelta <= .025 && energyDelta <= .18 && levelDelta <= 6 &&
      harmony != null && harmony <= 1 &&
      math.min(outgoing.pulse!, incoming.pulse!) >= .4) {
    beats = 8;
  }
  // Strength only scales compatible beat groups. Unknown or clearly
  // mismatched tracks retain the same conservative fallback.
  if (preferences.strength == SmartStrength.gentle) beats = math.max(1, beats ~/ 2);
  if (preferences.strength == SmartStrength.strong) beats *= 2;
  final period = 60 / a;
  while (beats > 1 && beats * period > cap) {
    beats ~/= 2;
  }
  return seconds(math.min(cap, beats * period));
}

bool _analysed(Song song) {
  final bpm = song.tempo, pulse = song.pulse, energy = song.energy,
      level = song.loudnessDb;
  return !song.analysisFailed && bpm != null && bpm.isFinite &&
      bpm >= 55 && bpm <= 200 && pulse != null && pulse.isFinite &&
      pulse >= .25 && energy != null && energy.isFinite &&
      energy >= 0 && energy <= 1 && level != null && level.isFinite &&
      level > -65;
}

const _notes = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];

int? _fifths(String? key) {
  final parts = key?.split(' ');
  if (parts == null || parts.length != 2) return null;
  final note = _notes.indexOf(parts.first);
  final mode = parts.last;
  if (note < 0 || !const ['major', 'minor'].contains(mode)) return null;
  return ((note + (mode == 'minor' ? 3 : 0)) * 7) % 12;
}

int? _distance(String? a, String? b) {
  final x = _fifths(a), y = _fifths(b);
  if (x == null || y == null) return null;
  final delta = (x - y).abs();
  return math.min(delta, 12 - delta);
}


/// Refine only Auto. The server measured these edges locally; missing, stale,
/// incompatible or low-confidence grids retain the original safe overlap.
/// Quiet lead-in/outro is covered when possible without skipping any samples.
Duration refineSmartOverlap(Duration base, Song outgoing, Song incoming,
    EdgeTiming? a, EdgeTiming? b, SmartPreferences preferences) {
  if (base <= Duration.zero || a == null || b == null) return base;
  final ceiling = math.min(preferences.maxSeconds.toDouble(),
      transitionLimit(outgoing, incoming).inMilliseconds / 1000);
  if (ceiling < .25) return base;
  final original = base.inMilliseconds / 1000;
  // Ensure some audible blend even when one edge is nearly silent. This is
  // a bounded extension, not a cut or a change to the user's chosen duration.
  final quietSum = a.quiet + b.quiet;
  final quietFloor = math.min(ceiling, quietSum >= 1 ? quietSum + .6 : .6);
  final target = math.min(ceiling, math.max(original, quietFloor));
  final x = a.beat, y = b.beat;
  if (original < 1.5 || x == null || y == null ||
      (x.period - y.period).abs() / x.period > .015) {
    return seconds(target);
  }
  final period = x.period;
  // A beat at incoming time y.phase coincides with outgoing time x.phase
  // relative to EOF when overlap = y.phase - x.phase (modulo period).
  final remainder = ((y.phase - x.phase) % period + period) % period;
  final lower = math.max(quietFloor, math.max(.75, target - period));
  final upper = math.min(ceiling, target + period);
  final nearest = ((target - remainder) / period).round();
  double? best;
  for (final k in [nearest, nearest - 1, nearest + 1]) {
    final candidate = remainder + k * period;
    if (candidate < lower || candidate > upper ||
        (x.period - y.period).abs() * candidate / period > .045) {
      continue;
    }
    if (best == null || (candidate - target).abs() < (best - target).abs()) {
      best = candidate;
    }
  }
  return seconds(best ?? target);
}

/// Power-shaped fade with a modest joint-peak guard. At the midpoint the
/// two gains are .625 (instead of .5), reducing the audible volume dip.
/// Full equal-power gains would sum to 1.414, so cap the sum at 1.25 to
/// limit peak growth on uncorrelated recordings without making false promises
/// of sample-accurate clipping protection in the OS mixer.
(double, double) blendGains(double progress) {
  final p = progress.clamp(0.0, 1.0);
  final a = math.cos(p * math.pi / 2), b = math.sin(p * math.pi / 2);
  final scale = math.min(1.0, 1.25 / (a + b));
  return (a * scale, b * scale);
}
