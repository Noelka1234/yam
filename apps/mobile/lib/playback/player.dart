import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart' show AudioSource, ProcessingState, UriAudioSource;

import '../data/client.dart';
import '../data/device.dart';
import '../data/models.dart';
import '../data/transitions.dart';
import 'output.dart';
import 'queue.dart';
import 'smart_transition.dart';

class _DjSession {
  _DjSession(this.mood, this.discovery, this.catalogue, this.client);
  final String mood, discovery;
  final reasons = <int, List<String>>{};
  final Catalogue catalogue;
  final YamClient client;
  Completer<void>? pending;
  bool exhausted = false, ranking = false;
  int lastRankMs = -1, lastSectionMs = -1;
  bool earlySections = false, sectionPending = false;
  DjSection? section;
  TransitionPolicy transition = TransitionPolicy.off;
}

/// A read-only recommendation batch. The current queue changes only if the
/// listener explicitly starts this exact plan.
class DjPlan {
  DjPlan._(this.mood, this.discovery, this._client, this._profile, this.songs, this._result);
  final String mood, discovery, _profile;
  final YamClient _client;
  final List<Song> songs;
  final Json _result;
  String? get preparationStatus {
    final value = _result['preparation'];
    if (value is! Map || value['ready'] is! int || value['total'] is! int) return null;
    return "${value['ready']} of ${value['total']} tracks analyzed for section joins. Start anytime; Yam plays full songs when no safe join is ready.";
  }
  List<String> reasons(int id) {
    final values = _result['reasons'];
    final reasons = values is Map ? values[id.toString()] : null;
    return reasons is List ? reasons.whereType<String>().toList() : const [];
  }
}

/// A single in-flight successor can become the foreground request at EOF.
/// The owner that claims it must also dispose it on cancellation or failure.
class _PendingFile {
  _PendingFile(this.song, this.client, this.profile, this.eq);
  final Song song;
  final YamClient client;
  final String? profile;
  final String eq;
  final cancellation = MediaCancellation();
  bool claimed = false, replan = false;
  TemporaryConversion? file;
}

class _PreparedTrack {
  const _PreparedTrack(this.source, this.song, this.local, this.smart, this.overlap, {this.conversion, this.trimQuietOutro = false, this.section});

  final AudioSource source;
  final Song song;
  final bool local, smart, trimQuietOutro;
  final Duration overlap;
  final TemporaryConversion? conversion;
  final DjSection? section;
}

class YamPlayer extends BaseAudioHandler with ChangeNotifier {
  YamPlayer(this.output, {bool? finiteConvertedPlayback})
      : _finiteConvertedPlayback = finiteConvertedPlayback ??
          (output is NativeOutput && Platform.isAndroid) {
    addListener(() { selection.value = (current?.id, order.index); });
    _updates = output.changes.listen((_) => _stateChanged());
    if (supportsDjSections) {
      _sectionUpdates = output.positions.listen((_) => unawaited(_requestDjSection()));
    }
    _errors = output.errors.listen((_) {
      if (_autoplayPending) {
        unawaited(stop().then((_) => save()));
      } else if (!_loading && _loaded) {
        final engine = output;
        unawaited(_retryOrFail(engine is DeckMixer ? engine.takeRecoveryReason() : null));
      }
    });
  }

  final Output output;
  StreamSubscription<Duration>? _sectionUpdates;
  // Playback controls can change without invalidating every visible song row.
  final selection = ValueNotifier<(int?, int)>((null, 0));
  // Only Android's affected native decoder uses materialized conversions.
  // Inject the same capability into controlled integration tests.
  final bool _finiteConvertedPlayback;
  bool _localEqEnabled = false;
  TemporaryConversion? _temporaryConversion;
  MediaCancellation? _conversionRequest;
  _PendingFile? _pending;
  bool _matchesPending(Song? song) {
    final work = _pending;
    return work != null && work.song == song && work.client == _api &&
        work.profile == _profile?.key && work.eq == _eqSignature(_profile?.eq.enabled ?? false);
  }
  TemporaryConversion? _nextConversion;
  Song? _nextConversionSong;
  YamClient? _nextConversionClient;
  String? _nextConversionProfile;
  String? _nextConversionEq;
  String _eqSignature(bool eq) => eq ? _profile?.eq.bands.join(",") ?? "" : "off";
  void _cancelNextConversion() {
    _pending?.cancellation.cancel();
    _pending = null;
  }
  TemporaryConversion? _takeNextConversion() {
    _cancelNextConversion();
    final ready = _nextConversion;
    _nextConversion = null;
    _nextConversionSong = null;
    _nextConversionClient = null;
    _nextConversionProfile = null;
    _nextConversionEq = null;
    return ready;
  }
  bool _matchesNextConversion(Song song, bool eq) =>
      _nextConversion != null && _nextConversionSong == song &&
      _nextConversionClient == _api && _nextConversionProfile == _profile?.key &&
      _nextConversionEq == _eqSignature(eq);
  Future<void> _retiringConversion = Future.value();
  TemporaryConversion? _takeConversion() {
    _conversionRequest?.cancel();
    _conversionRequest = null;
    final old = _temporaryConversion;
    _temporaryConversion = null;
    return old;
  }
  bool get preparingConversion => _loading && _conversionRequest != null;
  final order = PlayOrder();
  late final StreamSubscription<void> _updates, _errors;
  YamClient? _api;
  DeviceFiles? _files;
  Profile? _profile;
  Catalogue? _catalogue;
  bool _autoplay = true, _autoplayPending = false;
  int _autoplayRequest = 0;
  bool get autoplay => _autoplay;
  String? _revision;
  int _serial = 0, _saved = -1;
  bool _loading = false,
      _loaded = false,
      _wantsPlay = false,
      _converted = false,
      _local = false,
      _otherDevice = false;
  bool _finishing = false;
  Duration _offset = Duration.zero, _initial = Duration.zero;
  Future<int?>? _event;
  Future<void> _saving = Future.value();
  Timer? _timer;
  String? problem;
  void Function(String message)? message;
  _DjSession? _dj;
  int _djRequest = 0;
  String djDiscovery = 'balanced';
  bool _gapless = false;
  final _policies = <String, TransitionPolicy>{};
  String? _listKey;
  String? get listKey => _listKey;
  TransitionPolicy _temporary = TransitionPolicy.off;
  TransitionPolicy policyFor(String? key) => key == null ? (_dj?.transition ?? _temporary) :
      _policies[key] ?? TransitionPolicy.off;
  TransitionPolicy get policy => policyFor(_listKey);
  Future<void> Function(String key, Json data)? storePolicies;

  void _scope([String? key]) {
    _listKey = validListKey(key) ? key : null;
    _temporary = TransitionPolicy.off;
  }

  void restorePolicies(String key, Json data) {
    if (_profile?.key != key) return;
    final lists = data['lists'];
    if (lists is Map) {
      for (final entry in lists.entries) {
        final value = TransitionPolicy.parse(entry.value);
        if (validListKey(entry.key) && value != null) _policies[entry.key] = value;
      }
    }
    if (_revision != null && _saved == order.generation && _revision == data['revision']) {
      _scope(data['scope'] is String ? data['scope'] : null);
      if (_listKey == null) _temporary = TransitionPolicy.parse(data['temporary']) ?? TransitionPolicy.off;
    }
  }

  Future<void> persistPolicies() async {
    final key = _profile?.key;
    if (key == null) return;
    await storePolicies?.call(key, {
      'lists': {for (final entry in _policies.entries) entry.key: entry.value.toJson()},
      'scope': _listKey, 'temporary': _temporary.toJson(),
      'revision': _saved == order.generation ? _revision : null,
    });
  }

  AudioSource? _nativeCurrent;
  _PreparedTrack? _prepared;
  bool _preparedReady = false;
  int _planId = 0;
  Future<void> _preparing = Future.value();

  GaplessOutput? get _gaplessOutput {
    final engine = output;
    return engine is GaplessOutput && (engine.supportsGapless ||
        (_dj?.earlySections ?? false) && supportsDjSections) ? engine : null;
  }

  bool get supportsGapless => output is GaplessOutput && (output as GaplessOutput).supportsGapless;
  bool get gapless => supportsGapless && _gapless;
  bool get supportsDjSections => output is DeckMixer && (output as DeckMixer).supportsDjSections;
  bool get djEarlySections => _dj?.earlySections ?? false;

  bool get supportsSmartTransitions {
    final engine = output;
    return engine is SmartOutput && engine.supportsSmartTransitions;
  }


  /// A committed single-output overlap, rather than a merely staged candidate.
  Listenable? get crossfadeArtworkChanges {
    final engine = output;
    return engine is DeckMixer ? engine.mixedIncoming : null;
  }
  Song? get crossfadeIncoming {
    final engine = output, candidate = _prepared;
    if (engine is! DeckMixer || candidate == null ||
        engine.mixedIncoming.value != candidate.source || candidate.song.id == current?.id) {
      return null;
    }
    return candidate.song;
  }

  Song? get nextTrack {
    final index = order.next(automatic: true);
    return index == null ? null : order.songs[index];
  }

  bool applyPolicy(String? key, TransitionPolicy value) {
    if (key != null && !validListKey(key) || key == null && _listKey != null ||
        TransitionPolicy.parse(value.toJson()) == null) {
      throw const Failure('Invalid list or overlap.');
    }
    if (key != null) {
      _policies[key] = value;
    } else if (_dj != null) {
      _dj!.transition = supportsSmartTransitions ? value : TransitionPolicy.off;
    } else {
      _temporary = value;
    }
    final engine = output;
    final committed = key == _listKey && engine is DeckMixer && engine.transitionInProgress;
    if (!committed && key == _listKey) _planNext();
    notifyListeners();
    return !committed;
  }

  void setGapless(bool value) {
    if (_gapless == value) return;
    _gapless = value;
    if (!policy.enabled || policy.preset == TransitionPreset.auto &&
        !(output is DeckMixer && (output as DeckMixer).transitionInProgress)) {
      _planNext();
    }
    notifyListeners();
  }

  /// Optional cached edge loader owned by the active Library/profile.
  Future<WaveformEnvelope?> Function(Song, String, String)? transitionWaveform;

  Future<Duration> _qualityOverlap(Duration base, Song outgoing, Song incoming,
      TransitionPolicy selected, bool Function() valid) async {
    final loader = transitionWaveform, key = _profile?.key;
    if (selected.preset != TransitionPreset.auto || loader == null || key == null ||
        outgoing.duration - position <
            Duration(seconds: selected.preferences.maxSeconds + 4)) {
      return base;
    }
    var timedOut = false;
    try {
      // Only one server waveform worker is permitted. A bounded optional
      // refinement must not delay playback; if the next source is prepared
      // late, use the existing timing. The Library validates profile/epoch.
      final pair = await (() async {
        final a = await loader(outgoing, 'outro', key);
        if (timedOut || !valid() || a?.timing == null) return (a, null);
        final b = await loader(incoming, 'intro', key);
        return (a, b);
      })().timeout(const Duration(milliseconds: 1500), onTimeout: () {
        timedOut = true;
        return (null, null);
      });
      if (!valid()) return base;
      final refined = refineSmartOverlap(base, outgoing, incoming,
          pair.$1?.timing, pair.$2?.timing, selected.preferences);
      if (refined != base) {
        _playbackDiagnostic('smart timing baseMs=${base.inMilliseconds} refinedMs=${refined.inMilliseconds}');
      }
      return refined;
    } catch (_) {
      return base;
    }
  }

  // This method is deliberately not on the position tick or playback hot
  // path. Only a queue/mode/source change prepares the next original source.
  void _planNext() {
    final engine = _gaplessOutput, source = _nativeCurrent;
    if (_matchesPending(nextTrack)) {
      // Changing fade length, strength or repeat-all does not change bytes.
      _pending!.replan = true;
      return;
    }
    final plan = ++_planId, token = _serial;
    _cancelNextConversion();
    if (engine == null || source == null || !_loaded || _loading) return;
    bool valid() => plan == _planId && token == _serial && _loaded &&
        !_loading && _nativeCurrent == source && engine.activeSource == source;
    _preparing = _preparing.then((_) async {
      await _retiringConversion;
      if (!valid()) return;
      final next = order.next(automatic: true);
      final song = next == null ? null : order.songs[next];
      // Converted streams may have an uncertain duration, and reconnecting
      // or setting EQ uses the established direct playback path.
      final outgoing = current;
      final selected = policy;
      final candidate = _dj?.section;
      final section = candidate != null && supportsDjSections && candidate.from == outgoing?.id &&
          candidate.to == song?.id && candidate.start > position + const Duration(seconds: 3) &&
          selected.preset == TransitionPreset.auto && !_local && !_converted
          ? candidate : null;
      final useSmart = (supportsSmartTransitions || section != null) && engine is SmartOutput &&
          selected.enabled && outgoing?.id != song?.id;
      final trimQuietOutro = useSmart && gapless && selected.preset == TransitionPreset.auto &&
          (!(_profile?.eq.enabled ?? false) || _localEqEnabled) && engine is DeckMixer;
      final overlap = useSmart && outgoing != null && song != null
          ? (selected.preset == TransitionPreset.auto
              ? smartOverlap(outgoing, song, preferences: selected.preferences)
              : selected.overlap)
          : Duration.zero;
      // Only downloaded file pairs enter the native concatenated queue.
      // Smart overlaps standalone sources on separate decks.
      final eq = (_profile?.eq.enabled ?? false) && !_localEqEnabled;
      final normalAllowed = (useSmart || (gapless && _local && source is UriAudioSource &&
          source.uri.scheme == 'file')) && !_converted && song != null &&
          !eq && !requiresMP3(song);
      // Prepare at most one next conversion, only for a normal-length track
      // already playing from a finite file. The active decoder needs no
      // server stream, so this work does not compete with foreground network
      // playback. Very short tracks use the established on-demand fallback.
      final convertNext = _finiteConvertedPlayback && _temporaryConversion != null &&
          _api != null && _files != null && song != null && song.id != outgoing?.id &&
          (eq || requiresMP3(song)) &&
          (_matchesNextConversion(song, eq) ||
              (outgoing?.duration ?? Duration.zero) - position >= const Duration(seconds: 15));
      final allowed = normalAllowed || convertNext;
      final existing = _prepared;
      if (allowed && _preparedReady && existing != null &&
          existing.song == song && existing.smart == useSmart && existing.overlap == overlap &&
          existing.trimQuietOutro == trimQuietOutro && existing.section == section) {
        if (existing.conversion != null && _matchesNextConversion(song, eq)) return;
        if (useSmart && !existing.local && existing.conversion == null) return;
        final file = _files?.audio(song.id);
        if (existing.local && file != null && await file.exists() && valid()) return;
      }
      try {
        // Remove a stale successor before resolving a new candidate. The
        // old preparation remains recognizable if it crosses the boundary
        // during the asynchronous native playlist edit.
        if (!await engine.prepareNext(source, null) || !valid()) return;
        _prepared = null;
        _preparedReady = false;
        final reusable = convertNext && _matchesNextConversion(song, eq);
        if (!reusable) await _takeNextConversion()?.dispose();
        if (!allowed || !valid()) return;
        if (convertNext) {
          TemporaryConversion? conversion = reusable ? _nextConversion : null;
          if (conversion == null) {
            final work = _pending = _PendingFile(song, _api!, _profile?.key, _eqSignature(eq));
            final clock = Stopwatch()..start();
            try {
              conversion = await _files!.convertForPlayback(work.client, song, eq: eq,
                  cancellation: work.cancellation);
              if (work.claimed) {
                work.file = conversion;
                return;
              }
              if (!valid() || work.cancellation.cancelled || !_matchesPending(song)) {
                await conversion.dispose();
                return;
              }
              _nextConversion = conversion;
              _nextConversionSong = song;
              _nextConversionClient = work.client;
              _nextConversionProfile = work.profile;
              _nextConversionEq = work.eq;
              _playbackDiagnostic('successor ready elapsedMs=${clock.elapsedMilliseconds}');
            } finally {
              if (_pending == work) _pending = null;
            }
            if (_nativeSeek) return;
            if (work.replan) {
              _planNext();
              return;
            }
          }
          if (!valid()) return;
          // Direct mode merely caches the successor; it still opens at
          // natural EOF. Only explicitly chosen modes arm native handoff.
          if (!useSmart && !gapless) return;
          final incoming = AudioSource.file(conversion.file.path);
          final prepared = _PreparedTrack(incoming, song, false, useSmart, overlap,
              conversion: conversion, trimQuietOutro: trimQuietOutro);
          _prepared = prepared;
          final refined = useSmart && outgoing != null
              ? await _qualityOverlap(overlap, outgoing, song, selected, valid) : overlap;
          if (!valid()) return;
          final ready = useSmart
              ? await (engine is DeckMixer
                  ? engine.prepareSmart(source, incoming, refined, trimQuietOutro: trimQuietOutro)
                  : engine.prepareSmart(source, incoming, refined))
              : await engine.prepareNext(source, incoming);
          if (_prepared == prepared && valid()) {
            _preparedReady = ready;
            if (!ready) _prepared = null;
          }
          return;
        }
        final cached = _files?.audio(song.id);
        final local = cached != null && await cached.exists();
        if (!valid() || (!local && (!useSmart || _api == null))) return;
        final incoming = local
            ? AudioSource.file(cached.path)
            : YamSource(_api!, song.id, convert: false, eq: false,
                offset: Duration.zero, onTransportFailure: _transportFailure);
        final prepared = _PreparedTrack(incoming, song, local, useSmart, overlap,
            trimQuietOutro: trimQuietOutro, section: local ? null : section);
        _prepared = prepared;
        _preparedReady = false;
        final refined = useSmart && outgoing != null
            ? await _qualityOverlap(overlap, outgoing, song, selected, valid) : overlap;
        if (!valid()) return;
        final ready = useSmart
            ? await (engine is DeckMixer
                  ? engine.prepareSmart(source, incoming, refined, trimQuietOutro: trimQuietOutro, section: prepared.section)
                  : engine.prepareSmart(source, incoming, refined))
            : await engine.prepareNext(source, incoming);
        if (_prepared == prepared) {
          if (ready) {
            _preparedReady = true;
          } else if (valid()) {
            _prepared = null;
          }
        }
      } catch (_) {
        // Failed preloading must not replace the current track. On normal
        // completion the original direct open/fallback logic is still used.
        if (valid()) {
          _prepared = null;
          _preparedReady = false;
          try {
            await engine.prepareNext(source, null);
          } catch (_) {}
        }
      }
    });
  }

  bool _acceptNativeAdvance() {
    final engine = _gaplessOutput;
    final active = engine?.activeSource;
    if (active == null || active == _nativeCurrent) return true;
    final previous = _prepared;
    final next = order.next(automatic: true);
    if (engine is DeckMixer && engine.takeDjSectionHandoff()) {
      _event = null; // An intentional shorter set is neither a finish nor a skip.
    } else {
      _finishEvent('finish');
    }
    if (next == null) {
      unawaited(stop().then((_) => save()));
      return false;
    }
    if (previous == null || previous.source != active ||
        previous.song != order.songs[next]) {
      // A queue edit may race the native boundary. Never advance the
      // application queue to an unexpected prepared song.
      order.index = next;
      unawaited(_load(resume: _wantsPlay));
      return false;
    }
    _playbackDiagnostic('native handoff incomingMs=${output.position.inMilliseconds}');
    order.index = next;
    _nativeCurrent = active;
    _prepared = null;
    _preparedReady = false;
    final oldConversion = _temporaryConversion;
    _temporaryConversion = previous.conversion;
    if (_temporaryConversion != null) _takeNextConversion();
    // DeckMixer releases an outgoing deck asynchronously after the real
    // completion event. Do not delete its source until that cleanup finishes.
    if (oldConversion != null) {
      final cleanup = engine is DeckMixer ? engine.waitForRetiredDeck() : Future<void>.value();
      _retiringConversion = cleanup.whenComplete(oldConversion.dispose);
    }
    _converted = previous.conversion != null;
    _local = previous.local;
    _offset = _initial = Duration.zero;
    _event = null;
    _finishing = false;
    _announce();
    unawaited(save());
    _planNext();
    return true;
  }


  void selectDjDiscovery(String value) {
    if (!const ['familiar', 'balanced', 'discover'].contains(value)) return;
    djDiscovery = value;
    notifyListeners();
  }

  String? get djMood => _dj?.mood;
  String? get djStyle => _dj?.discovery;
  List<Song> get djUpcoming => _dj == null
      ? const [] : List.unmodifiable(order.songs.skip(order.index));

  Future<DjPlan> previewDj(String mood, Catalogue catalogue, {String discovery = 'balanced', bool earlyTransitions = false}) async {
    final client = _api;
    final profile = _profile?.key;
    if (client == null || profile == null) throw const Failure('Reconnect to your server first.');
    final result = await client.send('dj', data: {'mood': mood, 'discovery': discovery, if (earlyTransitions && supportsDjSections) 'sections': true});
    if (client != _api || profile != _profile?.key) throw const Failure('Your account changed. Refresh the preview.');
    return DjPlan._(mood, discovery, client, profile,
        List.unmodifiable(catalogue.resolve(ids(result['tracks']))), result);
  }

  List<String> djReason(int song) =>
      List.unmodifiable(_dj?.reasons[song] ?? const <String>[]);

  void _rememberDjReasons(_DjSession session, Json result, Iterable<Song> songs) {
    final reasons = result['reasons'];
    if (reasons is! Map) return;
    for (final song in songs) {
      final values = reasons[song.id.toString()];
      if (values is List) session.reasons[song.id] = values.whereType<String>().toList();
    }
  }

  void _stopDj() {
    _dj = null;
    _djRequest++;
  }

  Future<void> startDj(
    String mood,
    Catalogue catalogue, {
    String discovery = 'balanced',
    DjPlan? preview,
    bool mixTransitions = false,
    bool earlyTransitions = false,
  }) async {
    final client = _api;
    if (client == null) throw const Failure('Reconnect to your server first.');
    _cancelAutoplayOnEdit();
    final request = ++_djRequest;
    if (preview != null && (preview._client != client || preview._profile != _profile?.key ||
        preview.mood != mood || preview.discovery != discovery)) {
      throw const Failure('Your session changed. Refresh the DJ preview.');
    }
    final result = preview?._result ?? await client.send('dj', data: {
      'mood': mood, 'discovery': discovery,
      if (earlyTransitions && mixTransitions && supportsDjSections) 'sections': true,
    });
    if (request != _djRequest || _api != client) return;
    final picks = catalogue.resolve(preview?.songs.map((s) => s.id) ?? ids(result['tracks']));
    if (preview != null && picks.length != preview.songs.length) {
      throw const Failure('Your library changed. Refresh the DJ preview.');
    }
    if (picks.isEmpty) throw const Failure('No eligible songs for Yam DJ yet.');
    _stopDj();
    _cancelAutoplay();
    _skip();
    order.setShuffle(false);
    order.repeat = Repeat.off;
    _scope();
    order.replace(picks);
    _otherDevice = false;
    final session = _DjSession(mood, discovery, catalogue, client);
    session.earlySections = earlyTransitions && supportsDjSections;
    if (mixTransitions && supportsSmartTransitions || session.earlySections) {
      session.transition = const TransitionPolicy(TransitionPreset.auto);
    }
    _rememberDjReasons(session, result, picks);
    _dj = session;
    await _load();
  }

  /// Keep the currently playing track and its first prepared successor
  /// committed on both native platforms. Re-rank only a small later window
  /// with the current profile's real listening signals. No section cut is
  /// requested here: native renderers retain their existing safe timing.
  void djFeedback() => unawaited(_rankDj(force: true));

  Future<void> _requestDjSection() async {
    final session = _dj, outgoing = current, incoming = nextTrack, engine = output;
    if (session == null || !session.earlySections || session.sectionPending ||
        !supportsDjSections || engine is! DeckMixer || engine.transitionInProgress ||
        !session.transition.enabled || _api != session.client || _otherDevice ||
        !_loaded || _loading || !playing || _local || _converted ||
        _nativeCurrent is! YamSource || outgoing == null || incoming == null ||
        outgoing.id == incoming.id || outgoing.duration-position < const Duration(seconds: 20)) {
      return;
    }
    if (session.section?.from == outgoing.id && session.section?.to == incoming.id &&
        session.section!.start > position) {
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now-session.lastSectionMs < 3500) return;
    session.lastSectionMs = now;
    session.sectionPending = true;
    final serial = _serial, generation = order.generation, key = _profile?.key;
    bool valid() => _dj == session && _api == session.client && _profile?.key == key &&
        _serial == serial && order.generation == generation &&
        current?.id == outgoing.id && nextTrack?.id == incoming.id &&
        !engine.transitionInProgress && playing && session.transition.enabled;
    try {
      final result = await session.client.send('dj/plan',data: {
        'current':outgoing.id,'choices':[incoming.id],
        'sections':true,'after':position.inMilliseconds/1000,
        'mood':session.mood,'discovery':session.discovery,
      }).timeout(const Duration(seconds: 8));
      if (!valid() || result['current'] != outgoing.id || result['ranked'] is! List) return;
      for (final row in result['ranked'] as List) {
        if (row is! Map || row['id'] != incoming.id || row['candidates'] is! List ||
            row['sourceVersion'] is! String || row['targetVersion'] is! String ||
            row['sourceETag'] is! String || row['targetETag'] is! String) {
          continue;
        }
        for (final cue in row['candidates'] as List) {
          if (cue is! Map || cue['start'] is! num || cue['end'] is! num ||
              !(cue['start'] as num).isFinite || !(cue['end'] as num).isFinite) {
            continue;
          }
          final from = (cue['start'] as num)*1000, to = (cue['end'] as num)*1000;
          if (from<0 || to>outgoing.duration.inMilliseconds) continue;
          final section = DjSection(outgoing.id,incoming.id,
            Duration(milliseconds:from.round()), Duration(milliseconds:to.round()),
            row['sourceVersion'],row['targetVersion'],row['sourceETag'],row['targetETag']);
          if (section.validFor(outgoing.duration) &&
              section.start > position + const Duration(seconds: 5)) {
            if (!valid()) return;
            session.section = section;
            _planNext();
            return;
          }
        }
      }
    } catch (_) {
      // Optional analysis never interrupts the original source.
    } finally { session.sectionPending = false; }
  }

  Future<void> _rankDj({bool force = false}) async {
    final session = _dj, playingSong = current;
    if (session == null || playingSong == null || session.ranking ||
        _otherDevice || _api != session.client || order.shuffled ||
        order.repeat != Repeat.off || !_loaded || _loading ||
        !playing || order.index + 3 >= order.songs.length) {
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - session.lastRankMs < 3500) return;
    session.lastRankMs = now;
    session.ranking = true;
    final serial = _serial, generation = order.generation;
    final profile = _profile?.key, cursor = order.index;
    final seed = order.songs[cursor + 1].id;
    final choices = order.songs.skip(cursor + 2).take(4).map((s) => s.id).toList();
    bool valid() => identical(_dj,session) && _api == session.client &&
        _serial == serial && order.generation == generation &&
        _profile?.key == profile && order.index == cursor &&
        current?.id == playingSong.id && !_otherDevice && !order.shuffled &&
        order.repeat == Repeat.off && playing;
    try {
      final result = await session.client.send('dj/plan',data: {
        'current':seed, 'choices':choices, 'sections':false,
        if (session.earlySections && session.transition.enabled) 'rankSections':true,
        'mood':session.mood, 'discovery':session.discovery,
      }).timeout(const Duration(seconds: 8));
      if (!valid() || result['current'] != seed || result['ranked'] is! List) return;
      final ranked = <int>[], reasons = <int,List<String>>{};
      for (final row in result['ranked'] as List) {
        if (row is! Map || row['id'] is! int) return;
        final id = row['id'] as int;
        if (!choices.contains(id) || ranked.contains(id)) return;
        ranked.add(id);
        if (row['reasons'] is List) {
          reasons[id] = (row['reasons'] as List).whereType<String>().toList();
        }
      }
      if (ranked.isEmpty) return;
      ranked.addAll(choices.where((id) => !ranked.contains(id)));
      if (!valid()) return;
      session.reasons.addAll(reasons);
      for (var i = 0; i < ranked.length; i++) {
        final target = cursor + 2 + i;
        final from = order.songs.indexWhere((s) => s.id == ranked[i], target);
        if (from >= target) order.move(from, target);
      }
      notifyListeners();
      unawaited(save());
    } catch (_) {
      // Older servers or failed optional analysis retain the committed order.
    } finally { session.ranking = false; }
  }

  Future<void> _replenishDj() async {
    final session = _dj;
    if (session == null || session.exhausted ||
        _otherDevice || _api != session.client ||
        order.songs.length - order.index > 3) {
      return;
    }
    final inFlight = session.pending;
    if (inFlight != null) return inFlight.future;
    if (order.songs.length >= 1000) {
      session.exhausted = true;
      return;
    }
    final refill = session.pending = Completer<void>();
    try {
      final result = await session.client.send('dj', data: {
        'mood': session.mood,
        'discovery': session.discovery,
        'seed': order.songs.last.id,
        if (session.earlySections) 'sections': true,
        'exclude': order.songs.map((s) => s.id).toList(),
      }).timeout(const Duration(seconds: 8));
      if (_dj != session || _otherDevice || _api != session.client) return;
      final queued = order.songs.map((s) => s.id).toSet();
      final picks = session.catalogue.resolve(ids(result['tracks']))
          .where((song) => queued.add(song.id)).take(1000 - order.songs.length).toList();
      if (picks.isEmpty) {
        session.exhausted = true;
        return;
      }
      _rememberDjReasons(session, result, picks);
      for (final song in picks) {
        order.add(song);
      }
      notifyListeners();
      _planNext();
      unawaited(save());
      unawaited(_rankDj());
    } catch (_) {
      if (_dj == session) {
        session.exhausted = true;
        message?.call('Yam DJ could not find more songs. Your current queue is unchanged.');
      }
    } finally {
      session.pending = null;
      refill.complete();
    }
  }

  Song? get current => order.current;
  bool get playing => _loading || _autoplayPending ? _wantsPlay : _loaded && output.playing;
  bool get busy => _loading || _autoplayPending || output.state == ProcessingState.buffering;
  String get presenceState {
    if (current == null || output.state == ProcessingState.completed) return 'idle';
    if (_loaded && output.playing && output.state == ProcessingState.ready) return 'playing';
    if (playing) return 'buffering';
    return _loaded && _event != null ? 'paused' : 'idle';
  }
  bool get converted => _converted;
  Duration get position => _loaded ? output.position + _offset : _initial;
  Stream<Duration> get positions => output.positions.map((_) => position);

  void attach(
    YamClient? client,
    DeviceFiles files,
    Profile profile,
    Catalogue catalogue, {
    bool restore = true,
  }) {
    if (_profile?.key != profile.key) {
      _policies.clear();
      _scope();
    }
    if (_api != client || _profile?.key != profile.key) {
      if (_autoplayPending) unawaited(stop());
      _stopDj();
      _preparedReady = false;
    }
    _api = client;
    _files = files;
    _profile = profile;
    _catalogue = catalogue;
    _otherDevice = false;
    if (!restore) {
      _saved = -1;
      _planNext();
      return;
    }
    final stored = profile.resume;
    final queueIds = ids(stored['queue']);
    final available = catalogue.resolve(queueIds);
    final index = stored['index'] as int? ?? 0;
    final before = catalogue.resolve(queueIds.take(index)).length;
    _scope();
    order.replace(available, before);
    _initial = (index < queueIds.length && current?.id == queueIds[index])
        ? seconds(stored['position'] ?? 0)
        : Duration.zero;
    _revision = profile.revision;
    _saved = _revision != null && queueIds.length == available.length
        ? order.generation
        : -1;
    _announce();
    notifyListeners();
  }

  void updateProfile(Profile profile, {Catalogue? catalogue}) {
    final oldSignature = _eqSignature(_profile?.eq.enabled ?? false);
    _profile = profile;
    if (oldSignature != _eqSignature(profile.eq.enabled)) _planNext();
    if (catalogue != null) _catalogue = catalogue;
  }

  Future<void> detach() async {
    final temporary = _takeConversion();
    final nextTemporary = _takeNextConversion();
    _stopDj();
    _cancelAutoplay();
    _autoplay = true;
    _catalogue = null;
    _gapless = false;
    _policies.clear();
    _scope();
    _nativeCurrent = null;
    _prepared = null;
    _preparedReady = false;
    _planId++;
    djDiscovery = 'balanced';
    ++_serial;
    _timer?.cancel();
    _timer = null;
    _api = null;
    _profile = null;
    _files = null;
    _revision = null;
    _event = null;
    _loading = _loaded = _wantsPlay = _converted = _local = false;
    _initial = _offset = Duration.zero;
    _saved = -1;
    order.setShuffle(false);
    order.repeat = Repeat.off;
    _scope();
    order.replace([]);
    mediaItem.add(null);
    problem = null;
    try { await output.stop(); }
    finally { await temporary?.dispose(); await nextTemporary?.dispose(); }
    _publish();
  }

  void _announce([File? artwork]) {
    final song = current;
    if (song == null) {
      mediaItem.add(null);
      return;
    }
    mediaItem.add(
      MediaItem(
        id: song.id.toString(),
        title: song.title,
        artist: song.artist,
        album: song.album,
        duration: song.duration,
        artUri: artwork?.uri,
      ),
    );
    if (artwork == null && song.art != null) {
      final files = _files;
      files?.cover(_api, song.art).then((cover) {
        if (cover != null && current == song && _files == files) {
          _announce(cover);
        }
      });
    }
  }

  void _publish() {
    final state = _loading || _autoplayPending
        ? AudioProcessingState.loading
        : !_loaded
        ? AudioProcessingState.idle
        : switch (output.state) {
            ProcessingState.idle => AudioProcessingState.idle,
            ProcessingState.loading => AudioProcessingState.loading,
            ProcessingState.buffering => AudioProcessingState.buffering,
            ProcessingState.ready => AudioProcessingState.ready,
            ProcessingState.completed => AudioProcessingState.completed,
          };
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          playing ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
        ],
        androidCompactActionIndices: const [0, 1, 2],
        systemActions: const {MediaAction.seek},
        processingState: state,
        playing: playing && current != null,
        updatePosition: position,
      ),
    );
    notifyListeners();
  }

  void _stateChanged() {
    if (_loading || !_loaded || current == null) return;
    if (!_acceptNativeAdvance()) return;
    if (_autoplayPending) {
      if (!_wantsPlay || !output.playing) unawaited(stop().then((_) => save()));
      return;
    }
    _publish();
    if (output.state == ProcessingState.completed && !_finishing) {
      // A completion can race an explicit pause or an Android focus/noisy
      // interruption. Native just_audio retains playing=true on a normal
      // end, so don't autoplay a successor if the output has been paused.
      final resume = _wantsPlay && output.playing;
      _finishing = true;
      _playbackDiagnostic('native completion');
      _finishEvent('finish');
      final next = order.next(automatic: true);
      if (next == null) {
        if (!resume || !(_djAtEnd() || _autoplayAtEnd())) unawaited(stop().then((_) => save()));
      } else {
        order.index = next;
        unawaited(_load(resume: resume));
      }
      return;
    }
    if (output.playing && output.state == ProcessingState.ready) {
      if (_event == null) {
        _playbackDiagnostic('playing');
        _event = _startEvent(current!.id);
      }
      _timer ??= Timer.periodic(const Duration(seconds: 15), (_) => save());
    } else if (!output.playing) {
      _timer?.cancel();
      _timer = null;
    }
  }

  void setAutoplay(bool enabled) {
    if (_autoplay == enabled) return;
    _autoplay = enabled;
    if (!enabled && _dj == null) _cancelAutoplayOnEdit();
    notifyListeners();
  }

  void _cancelAutoplay() {
    _autoplayRequest++;
    _autoplayPending = false;
  }

  void _cancelAutoplayOnEdit() {
    if (_autoplayPending) unawaited(stop().then((_) => save()));
  }

  // If a DJ batch runs out while its adaptive refill is still in flight,
  // keep ownership of the session until it finishes. Otherwise stop()
  // invalidates the response and even a healthy server cannot continue.
  bool _djAtEnd() {
    final session = _dj, song = current;
    if (session == null || session.exhausted || song == null ||
        _otherDevice || _api != session.client || order.repeat != Repeat.off) {
      return false;
    }
    final request = ++_autoplayRequest, serial = _serial;
    _timer?.cancel();
    _timer = null;
    _autoplayPending = true;
    _publish();

    bool valid() => request == _autoplayRequest && _autoplayPending &&
        serial == _serial && _dj == session && _api == session.client &&
        !_otherDevice && current == song && order.repeat == Repeat.off &&
        _wantsPlay && output.playing;

    unawaited(() async {
      try {
        await _replenishDj();
        if (!valid()) return;
        final next = order.next(automatic: true);
        if (next == null) return;
        _autoplayPending = false;
        order.index = next;
        await _load();
      } finally {
        if (request == _autoplayRequest && _autoplayPending) {
          await stop();
          await save();
        }
      }
    }());
    return true;
  }

  bool _autoplayAtEnd() {
    final client = _api, song = current, profile = _profile;
    if (!_autoplay || client == null || song == null || profile == null ||
        _catalogue == null || _otherDevice || _dj != null ||
        order.repeat != Repeat.off || order.songs.length >= 100000) {
      return false;
    }
    final request = ++_autoplayRequest, serial = _serial,
        generation = order.generation;
    final excluded = order.songs.map((item) => item.id).toSet();
    _timer?.cancel();
    _timer = null;
    _autoplayPending = true;
    _publish();

    bool valid() => request == _autoplayRequest && _autoplayPending &&
        serial == _serial && generation == order.generation &&
        _api == client && _profile?.key == profile.key &&
        _autoplay && !_otherDevice && _dj == null &&
        order.repeat == Repeat.off && current == song &&
        order.next(automatic: true) == null && _wantsPlay && output.playing;

    unawaited(() async {
      try {
        final response = await client.send('autoplay/${song.id}',
            data: {'exclude': excluded.toList()})
            .timeout(const Duration(seconds: 8));
        if (!valid()) return;
        final tracks = response['tracks'], catalogue = _catalogue;
        if (response['seed'] != song.id || tracks is! List || catalogue == null) return;
        final limit = 100000 - order.songs.length;
        final picks = catalogue.resolve(tracks.whereType<int>().where(
          (id) => id > 0 && excluded.add(id),
        )).take(limit < 10 ? limit : 10).toList();
        if (picks.isEmpty) return;
        for (final pick in picks) {
          order.add(pick);
        }
        final next = order.next(automatic: true);
        if (next == null) return;
        _autoplayPending = false;
        order.index = next;
        _scope();
        await _load();
      } catch (_) {
        // Old servers, offline connections and no suitable tracks preserve
        // normal completed-queue stop.
      } finally {
        if (request == _autoplayRequest && _autoplayPending) {
          await stop();
          await save();
        }
      }
    }());
    return true;
  }

  Future<int?> _startEvent(int id) async {
    if (_api == null) return null;
    final history = _profile!.history;
    history.insert(0, id);
    if (history.length > 200) history.removeLast();
    try {
      final result = (await _api!.send('history/$id'))['play'];
      unawaited(_replenishDj());
      unawaited(_rankDj(force: true));
      unawaited(_requestDjSection());
      return result;
    } catch (_) {
      return null;
    }
  }

  void _finishEvent(String outcome) {
    final id = current?.id, api = _api, event = _event;
    _event = null;
    if (id == null || api == null || event == null) return;
    unawaited(
      event.then((play) async {
        if (play == null || _api != api) return;
        try {
          await api.send(
            'history/$play',
            method: 'PUT',
            data: {'track': id, 'outcome': outcome},
          );
          unawaited(_replenishDj());
          unawaited(_rankDj(force: true));
        } catch (_) {
          /* A missing outcome stays a weak play signal. */
        }
      }),
    );
  }

  void _skip() {
    if (current != null &&
        position.inSeconds < 30 &&
        position.inMilliseconds < current!.duration.inMilliseconds * 0.4) {
      _finishEvent('skip');
    }
    _event = null;
  }

  Future<void> save() {
    final client = _api;
    if (client == null || _otherDevice) return _saving;
    final generation = order.generation;
    final snapshot = {
      'index': order.index,
      'position': position.inMilliseconds / 1000,
    };
    final ids = generation == _saved
        ? null
        : order.songs.map((t) => t.id).toList();
    _saving = _saving.then((_) async {
      if (client != _api || generation != order.generation || _otherDevice) {
        return;
      }
      try {
        if (generation != _saved) {
          final result = await client.send(
            'me',
            method: 'PUT',
            data: {
              'playback': {...snapshot, 'queue': ids},
            },
          );
          if (client != _api) return;
          _revision = result['revision'];
          if (_revision != null && generation == order.generation) {
            _saved = generation;
            unawaited(persistPolicies());
          }
        } else {
          await client.send(
            'playback',
            method: 'PATCH',
            data: {...snapshot, 'revision': _revision},
          );
        }
      } on Failure catch (e) {
        if (e.status == 409 &&
            generation == order.generation &&
            _api == client) {
          _otherDevice = true;
          message?.call('Another device took over resume position.');
        }
      } catch (_) {
        /* Offline listening remains available. */
      }
    });
    return _saving;
  }

  Future<void> sendHandoff() async {
    final client = _api;
    if (client == null) throw const Failure('Reconnect to your server first.');
    if (current == null) throw const Failure('Choose a song first.');
    _stopDj();
    final wasFollowing = _otherDevice;
    _otherDevice = true;
    try {
      await pause();
      final song = current;
      if (client != _api || song == null) {
        throw const Failure('Playback changed. Try again.');
      }
      final traversal = order.handoffOrder;
      final state = {
        'queue': [for (final slot in traversal) order.songs[slot].id],
        'index': traversal.indexOf(order.index),
        'position': position.inMilliseconds.clamp(0, song.duration.inMilliseconds) / 1000,
        'repeat': order.repeat.index,
      };
      await _saving;
      if (client != _api) throw const Failure('Profile changed.');
      await client.send('handoff', method: 'PUT', data: state);
      message?.call('Playback ready on another device. Resume within 24 hours.');
    } catch (_) {
      if (client == _api) _otherDevice = wasFollowing;
      rethrow;
    }
  }

  Future<void> resumeHandoff(Json preview, Catalogue catalogue) async {
    final client = _api;
    if (client == null) throw const Failure('Reconnect to your server first.');
    if (catalogue.resolve([preview['song']['id'] as int]).isEmpty) {
      throw const Failure('Refresh your library to find this song.');
    }
    // Stop stale queued checkpoint requests from racing the fresh revision.
    final wasFollowing = _otherDevice;
    _otherDevice = true;
    Json transfer;
    try {
      await _saving;
      if (client != _api) throw const Failure('Profile changed.');
      transfer = await client.send('handoff/claim', data: {'token': preview['token']});
    } catch (_) {
      if (client == _api) _otherDevice = wasFollowing;
      rethrow;
    }
    if (client != _api) return;
    _stopDj();
    final state = transfer['playback'] as Json;
    final queueIds = ids(state['queue']);
    final available = catalogue.resolve(queueIds);
    final index = state['index'] as int;
    final before = catalogue.resolve(queueIds.take(index)).length;
    order.setShuffle(false);
    order.repeat = Repeat.values[state['repeat'] as int];
    _scope();
    order.replace(available, before);
    _revision = transfer['revision'] as String;
    _saved = available.length == queueIds.length ? order.generation : -1;
    _otherDevice = false;
    if (current == null) {
      await stop();
      return;
    }
    final at = current!.id == queueIds[index]
        ? seconds(state['position'] as num)
        : Duration.zero;
    await _load(at: at);
  }

  Future<void> start(List<Song> songs, [int at = 0, String? listKey]) async {
    _stopDj();
    if (songs.isEmpty) return;
    if (songs.length > 100000) {
      throw const Failure('Queue limit is 100,000 songs.');
    }
    _skip();
    _scope(listKey);
    order.replace(songs, at);
    _otherDevice = false;
    await _load();
  }

  Future<void> _load({
    Duration at = Duration.zero,
    bool resume = true,
    bool fallback = false,
    bool keepEvent = false,
    bool preferFile = false,
  }) async {
    final song = current, api = _api;
    if (song == null) return;
    _cancelAutoplay();
    final previous = _takeConversion();
    // Cleanup must wait only for the transfer we claim here. Once open,
    // _planNext can start another transfer that must never block this skip.
    final preparation = _preparing;
    final pending = !fallback && !preferFile && _matchesPending(song) ? _pending : null;
    if (pending != null) {
      pending.claimed = true;
      _pending = null;
      _conversionRequest = pending.cancellation;
    }
    final nextReady = _matchesNextConversion(song, _profile?.eq.enabled ?? false)
        && !fallback && !preferFile ? _takeNextConversion() : null;
    final staleNext = _takeNextConversion();
    TemporaryConversion? staging;
    final id = ++_serial;
    _seekRequest++;
    _nativeSeek = false;
    _timer?.cancel();
    _timer = null;
    _loading = true;
    _loaded = false;
    _wantsPlay = resume;
    _finishing = false;
    _nativeCurrent = null;
    _prepared = null;
    _preparedReady = false;
    _planId++;
    if (!keepEvent) _event = null;
    problem = null;
    _initial = at;
    _announce();
    _publish();
    try {
      await output.pause();
      if (id != _serial) return;
      if (previous != null || staleNext != null || nextReady != null) {
        // Release the native decoder before deleting its prior private file.
        await output.stop();
        await previous?.dispose();
        await staleNext?.dispose();
      }
      await preparation;
      await _retiringConversion;
      if (id != _serial) return;
      final cached = _files?.audio(song.id);
      final curve = _profile?.eq;
      final engine = output;
      _localEqEnabled = engine is LocalEqOutput && await (engine as LocalEqOutput).configureLocalEq(
          fallback ? null : curve);
      if (id != _serial) return;
      final eq = (curve?.enabled ?? false) && !_localEqEnabled;
      final useFile =
          cached != null &&
          !fallback &&
          (preferFile || api == null || !eq) &&
          await cached.exists();
      if (id != _serial) return;
      _local = useFile || preferFile;
      if (!useFile && (api == null || preferFile)) {
        throw const Failure('This song is not downloaded.');
      }
      _converted = !useFile && (eq || fallback || requiresMP3(song));
      final finite = _converted && _finiteConvertedPlayback;
      _offset = _converted && !finite ? at : Duration.zero;
      final AudioSource source;
      if (useFile) {
        source = AudioSource.file(cached.path);
      } else if (finite) {
        final store = _files;
        if (store == null) throw const Failure('Playback cache unavailable.');
        final request = MediaCancellation();
        _conversionRequest = request;
        _publish();
        try {
          if (pending != null) {
            staging = pending.file;
            if (staging == null) throw const Failure('Conversion interrupted. Retry this song.');
          } else {
            staging = nextReady ?? await store.convertForPlayback(api!, song, eq: eq, cancellation: request);
          }
        } finally {
          if (_conversionRequest == request) _conversionRequest = null;
        }
        if (id != _serial) return;
        source = AudioSource.file(staging.file.path);
      } else {
        source = YamSource(api!, song.id, convert: _converted, eq: eq,
          offset: _offset, onTransportFailure: _transportFailure);
      }
      // A seek during conversion only updates the requested file position,
      // not the transfer itself. This full finite MP3 has a real local EOF.
      await output.open(source, _converted && !finite ? Duration.zero : _initial);
      if (id != _serial) return;
      _temporaryConversion = staging;
      _nativeCurrent = source;
      _loading = false;
      _loaded = true;
      _playbackDiagnostic('source loaded');
      _publish();
      unawaited(save());
      if (_wantsPlay) unawaited(_begin(id));
      _planNext();
    } catch (e) {
      if (id != _serial) return;
      _loading = false;
      // Release a failed file before recursive fallback. Keep the requested
      // absolute position (the UI has not yet started the new decoder).
      await _retryOrFail(e is Failure ? e.message : null);
    } finally {
      if (pending != null) {
        await preparation;
        if (_conversionRequest == pending.cancellation) _conversionRequest = null;
        if (staging != pending.file) await pending.file?.dispose();
      }
      if (staging != null && staging != _temporaryConversion) await staging.dispose();
      await previous?.dispose();
      await staleNext?.dispose();
      if (nextReady != null && nextReady != _temporaryConversion) await nextReady.dispose();
    }
  }

  Future<void> _begin(int id) async {
    try {
      await output.play();
    } catch (_) {
      if (id == _serial && _loaded) await _retryOrFail();
    }
  }

  bool _nativeSeek = false;
  int _seekRequest = 0;

  // Support physical-device debugging without music names, IDs, paths,
  // server addresses, profile data, session headers or other private media.
  void _playbackDiagnostic(String event) {
    debugPrint('YamPlayback event=$event positionMs=${position.inMilliseconds} '
      'mode=${_temporaryConversion != null ? 'converted-file' : _local ? 'file' : _converted ? 'converted' : 'stream'} localEq=$_localEqEnabled '
      'state=${output.state.name} repeat=${order.repeat.name} '
      'queueSlot=${order.index} queueLength=${order.songs.length}');
  }

  void _transportFailure(YamSource source, String reason) {
    // A failed standby, cancelled old source or explicit seek must not
    // restart the current recording. Only active wanted playback recovers.
    if (_nativeCurrent != source || !_loaded || _loading || _nativeSeek || !_wantsPlay) return;
    unawaited(_retryOrFail(reason));
  }

  Future<void> _retryOrFail([String? reason]) async {
    _playbackDiagnostic(reason == null ? 'decoder recovery' : 'stream/clock recovery');
    if (_finiteConvertedPlayback && _converted && (_profile?.eq.enabled ?? false)) {
      // Finite conversion failed. Do not silently drop server EQ; the user
      // can disable it or retry explicitly, and the queue stays unchanged.
      _fail(reason ?? 'Could not prepare converted audio. Check the server and retry.');
    } else if (!_local && _converted && _files?.audio(current?.id ?? -1) != null) {
      message?.call('Playing the download without server EQ.');
      await _load(
        at: position,
        resume: _wantsPlay,
        keepEvent: true,
        preferFile: true,
      );
    } else if (!_converted && _api != null && !_local) {
      if (reason != null) message?.call('Playback stream interrupted. Retrying once as MP3.');
      await _load(
        at: position,
        resume: _wantsPlay,
        fallback: true,
        keepEvent: true,
      );
    } else {
      _fail(
        reason ?? 'Could not play this song. Check your connection and retry.',
      );
    }
  }

  void _fail(String text) {
    final temporary = _takeConversion();
    final nextTemporary = _takeNextConversion();
    _initial = position;
    _nativeCurrent = null;
    _prepared = null;
    _preparedReady = false;
    _planId++;
    problem = text;
    unawaited(output.stop().whenComplete(() async { await temporary?.dispose(); await nextTemporary?.dispose(); }));
    _timer?.cancel();
    _timer = null;
    _loading = _loaded = _wantsPlay = false;
    _publish();
    message?.call(text);
  }

  @override
  Future<void> play() async {
    if (current == null) return;
    if (_otherDevice) {
      _otherDevice = false;
      _saved = -1;
    }
    _wantsPlay = true;
    if (_loading || _autoplayPending) {
      _publish();
      return;
    }
    if (!_loaded) return _load(at: _initial);
    unawaited(_begin(_serial));
  }

  @override
  Future<void> pause() async {
    if (_autoplayPending) {
      await stop();
      await save();
      return;
    }
    _wantsPlay = false;
    await output.pause();
    _publish();
    unawaited(save());
  }

  @override
  Future<void> stop() async {
    final temporary = _takeConversion();
    final nextTemporary = _takeNextConversion();
    _cancelAutoplay();
    _stopDj();
    ++_serial;
    _timer?.cancel();
    _timer = null;
    _event = null;
    _nativeCurrent = null;
    _prepared = null;
    _preparedReady = false;
    _planId++;
    _loaded = _loading = _wantsPlay = false;
    _initial = _offset = Duration.zero;
    try { await output.stop(); }
    finally { await temporary?.dispose(); await nextTemporary?.dispose(); }
    // Publish idle *and* playing=false together to clear system controls.
    _publish();
  }

  @override
  Future<void> seek(Duration position) async {
    if (current == null) return;
    final target = seconds(
      (position.inMilliseconds / 1000).clamp(
        0,
        current!.duration.inMilliseconds / 1000,
      ),
    );
    _playbackDiagnostic('explicit seek targetMs=${target.inMilliseconds}');
    if (preparingConversion) {
      _initial = target;
      _publish();
      return;
    }
    if ((_converted && _temporaryConversion == null) || !_loaded || _autoplayPending) {
      return _load(
        at: target,
        resume: playing,
        fallback: _converted,
        keepEvent: true,
      );
    }
    final source = _nativeCurrent;
    final seekSerial = _serial;
    // The converted file always starts at zero. Seeking the current native
    // file changes neither the successor nor the bytes already in flight.
    // DeckMixer.seek resets the standby decoder and keeps a committed plan.
    if (source is YamSource) source.invalidateReads();
    final request = ++_seekRequest;
    _nativeSeek = true;
    try {
      await output.seek(target);
    } finally {
      if (request == _seekRequest) _nativeSeek = false;
    }
    _publish();
    unawaited(save());
    if (seekSerial == _serial && request == _seekRequest && _nativeCurrent == source &&
        _nextConversion != null && !_preparedReady) {
      _planNext();
    }
  }

  Future<void> applyEq() async {
    if (current != null && (_loaded || _loading)) {
      await _load(at: position, resume: playing, keepEvent: true);
    }
  }

  @override
  Future<void> skipToNext() => skipToQueueItem(order.next() ?? 0);
  @override
  Future<void> skipToPrevious() => skipToQueueItem(order.next(step: -1) ?? 0);
  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= order.songs.length) return;
    _skip();
    order.index = index;
    await _load();
  }

  void shuffle() {
    _cancelAutoplayOnEdit();
    _stopDj();
    order.setShuffle(!order.shuffled);
    _planNext();
    notifyListeners();
  }

  void repeat() {
    _cancelAutoplayOnEdit();
    _stopDj();
    order.repeat = Repeat.values[(order.repeat.index + 1) % 3];
    _planNext();
    notifyListeners();
  }

  void add(Song song, {bool next = false}) {
    _cancelAutoplayOnEdit();
    _stopDj();
    if (order.songs.length >= 100000) throw const Failure('Queue is full.');
    _scope();
    order.add(song, next: next);
    _planNext();
    if (order.songs.length == 1) _announce();
    _otherDevice = false;
    notifyListeners();
    unawaited(save());
  }

  void move(int from, int to) {
    _cancelAutoplayOnEdit();
    _stopDj();
    _scope();
    order.move(from, to);
    _planNext();
    _otherDevice = false;
    notifyListeners();
    unawaited(save());
  }

  Future<void> remove(int index) async {
    _cancelAutoplayOnEdit();
    _stopDj();
    final active = index == order.index;
    _scope();
    order.remove(index);
    _otherDevice = false;
    if (current == null) {
      await clear();
    } else if (active) {
      await _load(resume: playing);
    } else {
      _planNext();
      notifyListeners();
      unawaited(save());
    }
  }

  Future<void> clear() async {
    _stopDj();
    _otherDevice = false;
    _scope();
    order.replace([]);
    mediaItem.add(null);
    await stop();
    unawaited(save());
  }

  @override
  void dispose() {
    final temporary = _takeConversion();
    final nextTemporary = _takeNextConversion();
    _serial++;
    _cancelAutoplay();
    _stopDj();
    _timer?.cancel();
    _planId++;
    _nativeCurrent = null;
    _updates.cancel();
    _errors.cancel();
    _sectionUpdates?.cancel();
    final engine = output;
    if (engine is DeckMixer) {
      unawaited(engine.close().whenComplete(() async { await temporary?.dispose(); await nextTemporary?.dispose(); }));
    } else if (temporary != null || nextTemporary != null) {
      unawaited(engine.stop().whenComplete(() async { await temporary?.dispose(); await nextTemporary?.dispose(); }));
    }
    selection.dispose();
    super.dispose();
  }
}
