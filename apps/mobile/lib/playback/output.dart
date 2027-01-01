// Isolate the pinned just_audio byte-range API here. The stream contract is
// covered by the authenticated server integration test.
// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'package:flutter/foundation.dart' show debugPrint, ValueNotifier;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../data/client.dart';
import '../data/models.dart';
import 'smart_transition.dart' show blendGains;

part 'deck_mixer.dart';
part 'pcm_splice.dart';

/// The native player receives a local source ID. Only this Dart client handles
/// the session cookie. Byte ranges use an exclusive end here and inclusive HTTP.
class YamSource extends StreamAudioSource {
  YamSource(
    this.client,
    this.id, {
    required this.convert,
    required this.eq,
    required this.offset,
    this.onTransportFailure,
  });
  final YamClient client;
  final int id;
  final bool convert, eq;
  final Duration offset;
  final void Function(YamSource source, String reason)? onTransportFailure;
  int? _sourceLength;
  String? _etag, _sourceVersion;
  bool _sourceVersionConflict = false;
  bool matchesDjStamp(String version, String etag) =>
      !_sourceVersionConflict && _sourceLength != null && _sourceVersion == version &&
      _etag == etag && !etag.startsWith('W/');
  int _readEpoch = 0;
  bool _reported = false;

  // Explicit native seeks cancel old range reads. A delayed failure from an
  // obsolete HTTP request must not reload the new desired playback position.
  void invalidateReads() { _readEpoch++; _reported = false; }

  void _report(int epoch, String reason) {
    if (epoch != _readEpoch || _reported) return;
    _reported = true;
    onTransportFailure?.call(this, reason);
  }

  Future<Never> _reject(HttpClientResponse response, int epoch, String reason) async {
    // Cancel instead of draining a potentially very large erroneous full file.
    await response.listen((_) {}).cancel();
    _report(epoch, reason);
    throw Failure(reason);
  }

  Stream<List<int>> _checkedBody(HttpClientResponse response, int epoch, int? length) async* {
    var count = 0;
    try {
      await for (final chunk in response.timeout(const Duration(seconds: 35))) {
        count += chunk.length;
        if (length != null && count > length) throw const Failure('Audio response exceeded its declared length.');
        yield chunk;
      }
      if (length != null && count != length) throw const Failure('Audio response ended before its declared length.');
      if (count == 0) throw const Failure('Audio response was empty.');
    } catch (error) {
      // just_audio's StreamAudioSource proxy can swallow body-stream errors.
      // Surface a genuine transport failure to the active player once. An
      // ordinary cancellation (e.g. native seek or track skip) is not an error.
      _report(epoch, error is Failure ? error.message : 'Audio stream was interrupted.');
      rethrow;
    }
  }

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) =>
      _requestRange(start, end);

  Future<StreamAudioResponse> _requestRange(int? start, int? end,
      {MediaCancellation? cancellation, bool requireValidator = false}) async {
    if (!convert && (start != null && start < 0 ||
        end != null && (start == null || end <= start))) {
      throw const Failure('Invalid audio byte range.');
    }
    final epoch = _readEpoch;
    final HttpClientResponse r;
    try {
      r = await client.stream(
        id,
        start: start,
        end: end,
        mp3: convert,
        eq: eq,
        offset: offset,
        cancellation: cancellation,
      );
    } catch (error) {
      // A byte probe at EOF is a normal native extractor operation. Do not
      // treat a 416 probe itself as proof that audio became unplayable.
      if (error is! Failure || error.status != 416) {
        _report(epoch, 'Audio stream request failed.');
      }
      rethrow;
    }
    final type = r.headers.contentType;
    final range = r.headers.value(HttpHeaders.contentRangeHeader);
    final partial = r.statusCode == 206;
    final length = r.contentLength;
    final encoding = r.headers.value(HttpHeaders.contentEncodingHeader);
    if (type?.primaryType != 'audio' ||
        (encoding != null && encoding.toLowerCase() != 'identity') ||
        r.compressionState == HttpClientResponseCompressionState.decompressed) {
      return _reject(r, epoch, 'Unexpected or transformed audio response.');
    }
    final ranged = !convert && start != null;
    int? total, actualOffset;
    if (ranged) {
      // Only trust the origin's exact byte interval. Relabeling a 200 or
      // mismatched 206 as the requested offset lets a decoder repeat or
      // corrupt the tail of the song without a fatal exception.
      final match = range == null ? null : RegExp(r'^bytes (\d+)-(\d+)/(\d+)$').firstMatch(range);
      final first = match == null ? null : int.tryParse(match[1]!);
      final last = match == null ? null : int.tryParse(match[2]!);
      total = match == null ? null : int.tryParse(match[3]!);
      if (!partial || first == null || last == null || total == null ||
          first != start || last < first || last >= total ||
          length != last - first + 1 ||
          last != (end == null ? total : math.min(end, total)) - 1) {
        return _reject(r, epoch, 'Server did not return the requested audio byte range.');
      }
      actualOffset = first;
    } else {
      if (partial || r.statusCode != 200 || range != null || length == 0) {
        return _reject(r, epoch, 'Unexpected full audio response.');
      }
      if (!convert && length > 0) total = length;
    }
    if (!convert) {
      final tag = r.headers.value(HttpHeaders.etagHeader);
      final version = r.headers.value('X-Yam-Source-Version');
      if (_sourceVersion != null && version != _sourceVersion) {
        _sourceVersionConflict = true;
      }
      _sourceVersion ??= version;
      // A missing optional DJ validator disables early joins, not ordinary
      // playback. Existing length and ETag checks still fence source changes.
      if (requireValidator && (tag == null || tag.startsWith('W/'))) {
        return _reject(r, epoch, 'PCM original requires a stable version validator.');
      }
      if ((_sourceLength != null && total != null && _sourceLength != total) ||
          (_etag != null && tag != null && _etag != tag)) {
        return _reject(r, epoch, 'Audio file changed during playback.');
      }
      _sourceLength ??= total;
      _etag ??= tag;
    }
    return StreamAudioResponse(
      sourceLength: ranged ? total : null,
      offset: actualOffset,
      contentLength: length < 0 ? null : length,
      stream: _checkedBody(r, epoch, length < 0 ? null : length),
      contentType: type!.mimeType,
      rangeRequestsSupported: !convert &&
          (partial || r.headers.value(HttpHeaders.acceptRangesHeader)?.toLowerCase() == 'bytes'),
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

/// Platform-local EQ capability; mock outputs continue to use server EQ.
abstract interface class LocalEqOutput {
  Future<bool> configureLocalEq(CurveSettings? curve);
}

class LocalEqController {
  LocalEqController({MethodChannel? channel, bool? android})
      : _channel = channel ?? const MethodChannel('dev.noelka.yam/local_eq'),
        _android = android ?? Platform.isAndroid;
  final MethodChannel _channel;
  final bool _android;
  bool? _supported;
  List<int>? _bands;
  int _epoch = 0;
  int _owner = 0;
  int newOwner() => ++_owner;
  bool get enabled => _bands != null;

  Future<bool> configure(CurveSettings? curve) async {
    final epoch = ++_epoch;
    _bands = null;
    if (!_android) return false;
    try {
      await _channel.invokeMethod<void>('clear');
      if (epoch != _epoch || curve == null || !curve.enabled || curve.bands.length != 10) return false;
      _supported ??= await _channel.invokeMethod<bool>('supported') ?? false;
      if (epoch != _epoch || _supported != true) return false;
      _bands = List.unmodifiable(curve.bands);
      return true;
    } catch (_) {
      _supported = false;
      return false;
    }
  }

  Future<void> bind(int owner, int? session) async {
    final bands = _bands, epoch = _epoch;
    if (bands == null || session == null || session <= 0) return;
    bool ok = false;
    try {
      ok = await _channel.invokeMethod<bool>('set', {
        'owner': owner, 'session': session, 'bands': bands,
      }) ?? false;
    } catch (_) {}
    if (epoch != _epoch) return;
    if (!ok) {
      // Do not play a dry original while claiming EQ is enabled. The handler
      // retries once using the existing finite server conversion.
      _supported = false;
      await release(owner);
      throw const Failure('Native equalizer unavailable.');
    }
  }

  Future<void> release(int owner) async {
    if (!_android) return;
    try { await _channel.invokeMethod<void>('release', {'owner': owner}); }
    catch (_) {}
  }
}

class _NativeDeck implements DjSectionSpliceDeck {
  _NativeDeck({required bool automaticFocus, required LocalEqController eq})
      : _eq = eq, _owner = eq.newOwner(), _player = AudioPlayer(
          handleInterruptions: automaticFocus,
          handleAudioSessionActivation: automaticFocus,
          useLazyPreparation: !(Platform.isAndroid && _experimentalPcm || _iosSectionBuild),
        ) {
    _sessionChanges = _player.androidAudioSessionIdStream.listen((session) {
      if (!_closed && _eq.enabled && session != null && _opened) {
        unawaited(_eq.bind(_owner, session).catchError((Object _) {
          if (!_closed) _effectErrors.add(null);
        }));
      }
    });
  }
  final AudioPlayer _player;
  final LocalEqController _eq;
  final int _owner;
  late final StreamSubscription<int?> _sessionChanges;
  final _effectErrors = StreamController<void>.broadcast();
  bool _closed = false, _opened = false;
  _PcmSplice? _splice;
  _PcmRender? _render;
  PcmSourceStager? _stager;
  AudioSource? get _rawSource {
    final sequence = _player.sequenceState;
    final index = _player.playbackEvent.currentIndex;
    // During a splice, take identity and position from the same native
    // playback event. Media3 may broadcast the public sequence index later.
    if (_splice != null && index != null && index >= 0 && index < sequence.sequence.length) {
      return sequence.sequence[index];
    }
    return sequence.currentSource;
  }
  @override
  bool get supportsPcmSplice => (Platform.isAndroid && _experimentalPcm) || _iosSectionBuild;
  @override
  bool get isPcmMix => _splice != null && _rawSource == _splice!.mixed;
  @override
  Duration? get pcmMixStart => _splice?.mixStart;
  @override
  Duration? get duration => _splice?.duration(_rawSource, _player.duration) ?? _player.duration;
  @override
  Future<void> gain(double level) => _player.setVolume(level);
  @override
  Future<void> close() async {
    _closed = true;
    await _sessionChanges.cancel();
    await _eq.release(_owner);
    await _effectErrors.close();
    cancelPcmPreparation();
    final old = _splice;
    await _player.dispose();
    _splice = null;
    await old?.release();
  }

  @override
  void cancelPcmPreparation() {
    _render?.cancel();
    _render = null;
    _stager?.cancel();
    _stager = null;
  }

  @override
  Future<bool> preparePcmSplice(AudioSource outgoing, Duration outgoingDuration,
      AudioSource incoming, Duration overlap, {bool trimQuietOutro = false}) =>
      _prepareSplice(outgoing, outgoingDuration, incoming, overlap, trimQuietOutro: trimQuietOutro);

  @override
  Future<bool> prepareDjSectionSplice(AudioSource outgoing, Duration outgoingDuration,
      AudioSource incoming, DjSection section) async {
    // Only original authenticated streams are eligible. Cached downloads and
    // converted streams do not prove the same server source identity.
    if (outgoing is! YamSource || incoming is! YamSource ||
        !outgoing.matchesDjStamp(section.sourceVersion,section.sourceETag) ||
        !incoming.matchesDjStamp(section.targetVersion,section.targetETag) ||
        outgoing.id != section.from || incoming.id != section.to) {
      return false;
    }
    return _prepareSplice(outgoing,outgoingDuration,incoming,section.overlap,section:section);
  }

  Future<bool> _prepareSplice(AudioSource outgoing, Duration outgoingDuration,
      AudioSource incoming, Duration overlap, {bool trimQuietOutro = false,
      DjSection? section}) async {
    final incomingDuration = duration;
    if (!supportsPcmSplice || !_pcmSource(outgoing) || !_pcmSource(incoming) ||
        incomingDuration == null || activeSource != incoming || playing ||
        overlap < const Duration(milliseconds: 250) ||
        outgoingDuration <= overlap || incomingDuration <= overlap) {
      return false;
    }
    cancelPcmPreparation();
    final generation = _loadGeneration;
    final render = _render = _PcmRender();
    final stager = _stager = PcmSourceStager();
    File? file;
    Duration? mixStart;
    PcmStagedSource? from, to;
    bool keepIncoming = false;
    try {
      from = await stager.stage(outgoing);
      to = await stager.stage(incoming);
      if (section != null && (!from.matchesDjStamp(section.sourceVersion,section.sourceETag) ||
          !to.matchesDjStamp(section.targetVersion,section.targetETag))) {
        return false;
      }
      if (render.cancelled || generation != _loadGeneration || activeSource != incoming) return false;
      final result = await render.render(from.source, section?.start ?? outgoingDuration - overlap, to.source, overlap,
          trimQuietOutro: trimQuietOutro, exactSilenceOnly: _eq.enabled);
      if (result == null) return false;
      (file, mixStart) = result;
      if (section != null && (mixStart-section.start).abs() > const Duration(milliseconds: 20)) return false;
      if (render.cancelled || generation != _loadGeneration || activeSource != incoming ||
          !from.matchesCurrent || !to.matchesCurrent) {
        return false;
      }
      keepIncoming = true;
    } catch (_) {
      return false;
    } finally {
      await from?.release();
      if (!keepIncoming) {
        await to?.release();
        if (file != null) {
          try { await file.delete(); } on FileSystemException { /* Already removed. */ }
        }
      }
      stager.finish();
      if (_stager == stager) _stager = null;
      if (_render == render) _render = null;
    }
    if (render.cancelled || generation != _loadGeneration || activeSource != incoming ||
        !to.matchesCurrent) {
      await to.release();
      try { await file.delete(); } on FileSystemException { /* Already removed. */ }
      return false;
    }
    final splice = _PcmSplice(outgoing, outgoingDuration, incoming, incomingDuration,
        overlap, mixStart, file, to);
    _splice = splice;
    try {
      await _player.setAudioSources([splice.mixed, splice.continuation], initialPosition: Duration.zero);
      if (generation == _loadGeneration && _eq.enabled) {
        final session = _player.androidAudioSessionId;
        if (session == null || session <= 0) throw const Failure('Audio session unavailable for native EQ.');
        await _eq.bind(_owner, session);
      }
      if (generation == _loadGeneration && _splice == splice && isPcmMix &&
          state == ProcessingState.ready) {
        return true;
      }
    } catch (_) { /* The original standby path can be reopened. */ }
    if (_splice == splice && generation == _loadGeneration) {
      // Stop before removing a file the native decoder may have opened.
      await _player.stop();
      _splice = null;
    }
    // If a newer open/stop superseded this load, its cleanup owns the clip.
    if (_splice != splice) await splice.release();
    return false;
  }

  @override
  Future<void> seekPcmOffset(Duration offset) async {
    if (!isPcmMix || playing) throw StateError('PCM clip is not staged');
    await _player.seek(offset < Duration.zero ? Duration.zero :
        offset > _splice!.overlap ? _splice!.overlap : offset, index: 0);
  }

  // Explicit seek/edit cancels a committed splice and restores the original
  // logical recording at its absolute position, without exposing WAV/clip IDs.
  Future<void> _restoreLogical(Duration at) async {
    final splice = _splice, source = activeSource;
    if (splice == null || source == null) return;
    // setAudioSources preserves the player's latest requested play/pause;
    // never replay an obsolete saved play state after an explicit pause.
    await _player.setAudioSources([source], initialPosition: at);
    if (_eq.enabled) {
      final session = _player.androidAudioSessionId;
      if (session == null || session <= 0) throw const Failure('Audio session unavailable for native EQ.');
      await _eq.bind(_owner, session);
    }
    if (_splice == splice) _splice = null;
    await splice.release();
  }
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
  AudioSource? get activeSource => _splice?.logical(_rawSource) ?? _rawSource;

  @override
  Future<bool> prepareNext(AudioSource current, AudioSource? next) =>
      _edit((generation) async {
        bool valid() => generation == _loadGeneration && activeSource == current;
        if (!valid()) return false;
        if (isPcmMix) {
          await _restoreLogical(position);
          if (!valid()) return false;
        }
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
          // Incoming clipped continuation retains its offset mapping; the
          // previous mixed WAV is no longer in the native playlist.
          if (_splice != null && _rawSource == _splice!.continuation) {
            await _splice!.releaseMixed();
          }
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
  Duration get position => _player.position + (_splice?.offset(_rawSource) ?? Duration.zero);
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
  Stream<void> get errors => Stream<void>.multi((events) {
    final native = _player.errorStream.where((error) =>
      error.index == null || error.index == _player.currentIndex ||
      _player.processingState != ProcessingState.ready).listen((_) => events.add(null));
    final effects = _effectErrors.stream.listen((_) => events.add(null));
    events.onCancel = () async { await native.cancel(); await effects.cancel(); };
  });
  @override
  Stream<Duration> get positions => _player.positionStream.map((raw) =>
      _splice == null ? raw : position);
  @override
  Future<void> open(AudioSource source, Duration position) async {
    cancelPcmPreparation();
    final generation = ++_loadGeneration;
    await _mutations;
    if (generation != _loadGeneration) return;
    _opened = false;
    final old = _splice;
    await _player.setAudioSources([source], initialPosition: position);
    if (_splice == old) _splice = null;
    await old?.release();
    if (generation != _loadGeneration) return;
    if (_eq.enabled) {
      final session = _player.androidAudioSessionId;
      if (session == null || session <= 0) throw const Failure('Audio session unavailable for native EQ.');
      await _eq.bind(_owner, session);
    }
    _opened = true;
  }

  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> seek(Duration position) async {
    if (_splice != null) {
      await _restoreLogical(position);
    } else {
      await _player.seek(position);
    }
  }
  @override
  Future<void> stop() async {
    cancelPcmPreparation();
    final generation = ++_loadGeneration;
    await _mutations;
    if (generation == _loadGeneration) {
      _opened = false;
      await _player.stop();
      await _eq.release(_owner);
      final old = _splice;
      _splice = null;
      await old?.release();
    }
  }
}

/// Android has a shared focus/session controller for its two decks. iOS
/// retains just_audio's original automatic session handling and one deck.
class NativeOutput extends DeckMixer implements LocalEqOutput {
  factory NativeOutput() => NativeOutput._(LocalEqController());
  NativeOutput._(this._eq) : super(
      () => _NativeDeck(automaticFocus: !Platform.isAndroid && !_iosSectionBuild, eq: _eq),
      enableSmart: Platform.isAndroid,
      enableDjSections: Platform.isAndroid && _experimentalPcm && _experimentalDjSections || _iosSectionBuild,
      session: Platform.isAndroid || _iosSectionBuild ? _ManagedPlaybackSession() : null,
    );
  final LocalEqController _eq;
  @override
  Future<bool> configureLocalEq(CurveSettings? curve) => _eq.configure(curve);
}
