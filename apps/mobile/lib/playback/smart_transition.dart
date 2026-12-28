import 'dart:math' as math;

import '../data/models.dart';
import '../data/transitions.dart';

/// The native planner uses the same conservative rules as the web planner.
/// All inputs come from Yam's existing local analysis; no audio is decoded or
/// inspected here, and a beat-length overlap is not beat-phase synchronization.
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
