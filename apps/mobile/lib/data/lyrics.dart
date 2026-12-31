import 'dart:convert';

import 'models.dart';

class LyricsLine {
  const LyricsLine(this.text, this.milliseconds);
  final String text;
  final int? milliseconds;
}

class TrackLyrics {
  TrackLyrics._(this.synced, Iterable<LyricsLine> lines)
    : lines = List.unmodifiable(lines);
  final bool synced;
  final List<LyricsLine> lines;
  static const maxBytes = 256 * 1024;
  static const maxCacheBytes = 1024 * 1024;

  factory TrackLyrics.fromJson(Json json) {
    final synced = json['synced'], entries = json['lines'];
    if (synced is! bool || entries is! List || entries.length > 4000) {
      throw const Failure('Invalid local lyrics.');
    }
    var total = 0, prior = -1;
    final lines = <LyricsLine>[];
    for (final entry in entries) {
      if (entry is! Map || entry['text'] is! String) {
        throw const Failure('Invalid local lyrics.');
      }
      final text = entry['text'] as String;
      total += utf8.encode(text).length;
      final stamp = entry['time_ms'];
      if (total > maxBytes ||
          synced &&
              (stamp is! int ||
                  stamp < 0 ||
                  stamp < prior ||
                  stamp > 2000000000)) {
        throw const Failure('Invalid local lyrics.');
      }
      if (synced) prior = stamp as int;
      lines.add(LyricsLine(text, synced ? stamp as int : null));
    }
    return TrackLyrics._(synced, lines);
  }

  Json toJson() => {
    'synced': synced,
    'lines': [
      for (final line in lines)
        {'text': line.text, if (synced) 'time_ms': line.milliseconds},
    ],
  };

  /// Rightmost line at or before the player's actual position, including seeks.
  int activeIndex(Duration position) {
    if (!synced) return -1;
    var lo = 0, hi = lines.length;
    final time = position.inMilliseconds;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (lines[mid].milliseconds! <= time) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo - 1;
  }
}
