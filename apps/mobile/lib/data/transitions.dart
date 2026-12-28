import 'dart:math' as math;

import 'models.dart';

enum TransitionPreset { auto, fade, custom }
enum TransitionUnit { seconds, beats, bars }

enum SmartStrength { gentle, balanced, strong }

/// Global adaptive defaults, independent of explicitly edited song pairs.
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


/// Stored only for an ordered pair on this device and signed-in profile.
class PairTransition {
  const PairTransition(this.preset, this.overlap);
  final TransitionPreset preset;
  final Duration overlap;

  static PairTransition? parse(dynamic value) {
    if (value is! Map) return null;
    final preset = TransitionPreset.values.where((p) => p.name == value['preset']).firstOrNull;
    final ms = value['ms'];
    if (preset == null || ms is! int || ms < 250 || ms > 10000) return null;
    return PairTransition(preset, Duration(milliseconds: ms));
  }

  Json toJson() => {'preset': preset.name, 'ms': overlap.inMilliseconds};
}

String transitionPairKey(int from, int to) => '$from:$to';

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

/// Bounded local peak envelope; never assume missing audio or fabricate it.
class WaveformEnvelope {
  WaveformEnvelope._(this.duration, this.peaks);
  final double duration;
  final List<double> peaks;

  static WaveformEnvelope? parse(Json value, String edge) {
    final duration = value['duration'], peaks = value['peaks'];
    if (value['edge'] != edge || duration is! num || !duration.isFinite ||
        duration <= 0 || duration > 12.1 || peaks is! List ||
        peaks.isEmpty || peaks.length > 96 ||
        peaks.any((v) => v is! num || !v.isFinite || v < 0 || v > 1)) {
      return null;
    }
    return WaveformEnvelope._(duration.toDouble(),
      List.unmodifiable(peaks.map((v) => (v as num).toDouble())));
  }
}
