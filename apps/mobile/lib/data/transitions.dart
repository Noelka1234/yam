import 'dart:math' as math;

import 'models.dart';

enum TransitionPreset { off, auto, fade, custom }
extension TransitionLabel on TransitionPreset {
  String get label => name[0].toUpperCase()+name.substring(1);
}

enum TransitionUnit { seconds, beats, bars }

enum SmartStrength { gentle, balanced, strong }

/// Adaptive limits are part of the list policy.
class SmartPreferences {
  const SmartPreferences({
    this.strength = SmartStrength.balanced, this.maxSeconds = 6,
  });
  final SmartStrength strength;
  final int maxSeconds;

  static SmartPreferences parse(dynamic value) {
    if (value is! Map) return const SmartPreferences();
    final strength = SmartStrength.values.where((item) => item.name == value['strength']).firstOrNull;
    final limit = value['maxSeconds'];
    return SmartPreferences(
      strength: strength ?? SmartStrength.balanced,
      maxSeconds: limit is int && limit >= 1 && limit <= 10 ? limit : 6,
    );
  }

  Json toJson() => {'strength': strength.name, 'maxSeconds': maxSeconds};
}


/// Per-profile, device-local policy. No legacy ordered-pair keys are read.
class TransitionPolicy {
  const TransitionPolicy(this.preset, [this.overlap = const Duration(seconds: 4),
    this.preferences = const SmartPreferences()]);
  static const off = TransitionPolicy(TransitionPreset.off);
  final TransitionPreset preset;
  final Duration overlap;
  final SmartPreferences preferences;
  bool get enabled => preset != TransitionPreset.off;

  static TransitionPolicy? parse(dynamic value) {
    if (value is! Map) return null;
    final preset = TransitionPreset.values.where((p) => p.name == value['preset']).firstOrNull;
    final ms = value['ms'];
    if (preset == null || ms is! int || ms < 250 || ms > 10000) return null;
    return TransitionPolicy(preset, Duration(milliseconds: ms), SmartPreferences.parse(value));
  }

  Json toJson() => {'preset': preset.name, 'ms': overlap.inMilliseconds, ...preferences.toJson()};
}

bool validListKey(Object? key) => key is String &&
    RegExp(r'^(playlist:\d+|mix:.{1,160})$').hasMatch(key);

Duration transitionLimit(Song outgoing, Song incoming) => Duration(
  milliseconds: math.min(10000,
    math.min(outgoing.duration.inMilliseconds ~/ 2, incoming.duration.inMilliseconds ~/ 2)),
);

double? transitionSeconds(double amount, TransitionUnit unit, double? bpm) {
  if (!amount.isFinite) return null;
  if (unit == TransitionUnit.seconds) return amount;
  if (bpm == null || !bpm.isFinite || bpm <= 0) return null;
  return amount * 60 / bpm * (unit == TransitionUnit.bars ? 4 : 1);
}

/// A measured local beat grid, relative to the waveform edge.
class EdgeBeat {
  const EdgeBeat(this.period, this.phase, this.confidence);
  final double period, phase, confidence;

  static EdgeBeat? parse(dynamic value) {
    if (value is! Map) return null;
    final period = value['period'], phase = value['phase'], confidence = value['confidence'];
    if (period is! num || phase is! num || confidence is! num ||
        !period.isFinite || !phase.isFinite || !confidence.isFinite ||
        period < .29 || period > 1.12 || phase < 0 || phase >= period ||
        confidence < .75 || confidence > 1) {
      return null;
    }
    return EdgeBeat(period.toDouble(), phase.toDouble(), confidence.toDouble());
  }
}

class EdgeTiming {
  const EdgeTiming(this.quiet, this.beat);
  final double quiet;
  final EdgeBeat? beat;

  static EdgeTiming? parse(dynamic value) {
    if (value is! Map) return null;
    final quiet = value['quiet'];
    if (quiet is! num || !quiet.isFinite || quiet < 0 || quiet > 4) return null;
    return EdgeTiming(quiet.toDouble(), EdgeBeat.parse(value['beat']));
  }
}

/// Bounded local peak envelope; never assume missing audio or fabricate it.
class WaveformEnvelope {
  WaveformEnvelope._(this.duration, this.peaks, this.timing);
  final double duration;
  final List<double> peaks;
  final EdgeTiming? timing;

  static WaveformEnvelope? parse(Json value, String edge) {
    final duration = value['duration'], peaks = value['peaks'];
    if (value['edge'] != edge || duration is! num || !duration.isFinite ||
        duration <= 0 || duration > 12.1 || peaks is! List ||
        peaks.isEmpty || peaks.length > 96 ||
        peaks.any((v) => v is! num || !v.isFinite || v < 0 || v > 1)) {
      return null;
    }
    return WaveformEnvelope._(duration.toDouble(),
      List.unmodifiable(peaks.map((v) => (v as num).toDouble())),
      EdgeTiming.parse(value['timing']));
  }
}
