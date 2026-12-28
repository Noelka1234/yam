// Isolate the pinned just_audio byte-range API here. The stream contract is
// covered by the authenticated server integration test.
// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';

import '../data/client.dart';
import '../data/models.dart';

part 'deck_mixer.dart';

/// The native player receives a local source ID. Only this Dart client handles
/// the session cookie. Byte ranges use an exclusive end here and inclusive HTTP.
class YamSource extends StreamAudioSource {
  YamSource(
    this.client,
    this.id, {
    required this.convert,
    required this.eq,
    required this.offset,
  });
  final YamClient client;
  final int id;
  final bool convert, eq;
  final Duration offset;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final r = await client.stream(
      id,
      start: start,
      end: end,
      mp3: convert,
      eq: eq,
      offset: offset,
    );
    final type = r.headers.contentType;
    final range = r.headers.value(HttpHeaders.contentRangeHeader);
    final partial = r.statusCode == 206;
    final length = r.contentLength;
    final total = range == null ? null : int.tryParse(range.split('/').last);
    if (type?.primaryType != 'audio' ||
        partial && (length < 0 || total == null)) {
      await r.drain<void>();
      throw const Failure('Unexpected audio response.');
    }
    return StreamAudioResponse(
      sourceLength: total,
      offset: partial ? start : null,
      contentLength: length < 0 ? null : length,
      stream: r.timeout(const Duration(seconds: 35)),
      contentType: type!.mimeType,
      rangeRequestsSupported:
          !convert &&
          r.headers.value(HttpHeaders.acceptRangesHeader) == 'bytes',
    );
  }
}

bool requiresMP3(Song song) =>
    Platform.isIOS && ['ogg', 'opus'].contains(song.format);

abstract interface class Output {
  bool get playing;
  Duration get position;
  ProcessingState get state;
  Stream<void> get changes;
  Stream<void> get errors;
  Stream<Duration> get positions;
  Future<void> open(AudioSource source, Duration position);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> stop();
}

/// Optional native queue capability. A prepared pair stays on one audio
/// engine, so platform scheduling rather than a Dart timer joins the tracks.
abstract interface class GaplessOutput implements Output {
  bool get supportsGapless;
  AudioSource? get activeSource;
  Future<bool> prepareNext(AudioSource current, AudioSource? next);
}

/// Optional standalone original-source overlap. A zero fade uses the
/// direct path. The application advances only on a native completion.
abstract interface class SmartOutput implements GaplessOutput {
  bool get supportsSmartTransitions;
  Future<bool> prepareSmart(AudioSource current, AudioSource? next, Duration overlap);
}

/// One native player; used alone on iOS, and at most twice on Android.
abstract interface class FadeDeck implements GaplessOutput {
  Duration? get duration;
  Future<void> gain(double level);
  Future<void> close();
}

class _NativeDeck implements FadeDeck {
  _NativeDeck({required bool automaticFocus})
      : _player = AudioPlayer(
          handleInterruptions: automaticFocus,
          handleAudioSessionActivation: automaticFocus,
        );
  final AudioPlayer _player;
  @override
  Duration? get duration => _player.duration;
  @override
  Future<void> gain(double level) => _player.setVolume(level);
  @override
  Future<void> close() => _player.dispose();
  Future<void> _mutations = Future.value();
  int _loadGeneration = 0;

  // Serialize only short playlist edits. A replacement load must still be
  // interruptible by a newer skip or stop, as it was with a single source.
  Future<bool> _edit(Future<bool> Function(int) action) {
    final generation = _loadGeneration;
    final task = _mutations.then((_) async {
      if (generation != _loadGeneration) return false;
      return action(generation);
    });
    _mutations = task.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return task;
  }

  @override
  bool get supportsGapless => Platform.isAndroid;
  @override
  AudioSource? get activeSource => _player.sequenceState.currentSource;

  @override
  Future<bool> prepareNext(AudioSource current, AudioSource? next) =>
      _edit((generation) async {
        bool valid() => generation == _loadGeneration && activeSource == current;
        if (!valid()) return false;
        // Authenticated StreamAudioSource playback remains single-item;
        // native playlist preloading is restricted to downloaded files.
        if (next != null && (current is! UriAudioSource || current.uri.scheme != 'file' ||
            next is! UriAudioSource || next.uri.scheme != 'file')) {
          return false;
        }
        // Only the active track and its immediate successor are retained.
        final before = _player.currentIndex ?? 0;
        if (before > 0) {
          await _player.removeAudioSourceRange(0, before);
          // The Dart playlist reports a clamped index immediately, before
          // ExoPlayer has acknowledged the new native index. Wait for the
          // real index before appending, or a stale index could look like
          // an automatic advance into the newly added track.
          await _player.playbackEventStream
              .firstWhere((event) => event.currentIndex == 0)
              .timeout(const Duration(seconds: 2));
        }
        if (!valid()) return false;
        if (_player.sequence.length > 1) {
          await _player.removeAudioSourceRange(1, _player.sequence.length);
        }
        if (!valid()) return false;
        if (next != null) await _player.addAudioSource(next);
        return generation == _loadGeneration &&
            (activeSource == current || activeSource == next);
      });
  @override
  bool get playing => _player.playing;
  @override
  Duration get position => _player.position;
  @override
  ProcessingState get state => _player.processingState;
  @override
  Stream<void> get changes => Stream<void>.multi((events) {
    final state = _player.playerStateStream.listen((_) => events.add(null));
    final index = _player.sequenceStateStream.listen((_) => events.add(null));
    events.onCancel = () async {
      await state.cancel();
      await index.cancel();
    };
  });
  @override
  Stream<void> get errors => _player.errorStream.where((error) =>
      error.index == null || error.index == _player.currentIndex ||
      _player.processingState != ProcessingState.ready);
  @override
  Stream<Duration> get positions => _player.positionStream;
  @override
  Future<void> open(AudioSource source, Duration position) async {
    final generation = ++_loadGeneration;
    await _mutations;
    if (generation != _loadGeneration) return;
    await _player.setAudioSources([source], initialPosition: position);
  }

  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> seek(Duration position) => _player.seek(position);
  @override
  Future<void> stop() async {
    final generation = ++_loadGeneration;
    await _mutations;
    if (generation == _loadGeneration) await _player.stop();
  }
}

/// Android has a shared focus/session controller for its two decks. iOS
/// retains just_audio's original automatic session handling and one deck.
class NativeOutput extends DeckMixer {
  NativeOutput() : super(
      () => _NativeDeck(automaticFocus: !Platform.isAndroid),
      enableSmart: Platform.isAndroid,
      session: Platform.isAndroid ? _AndroidPlaybackSession() : null,
    );
}
