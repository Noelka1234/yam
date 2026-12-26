import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart' show AudioSource, ProcessingState;

import '../data/client.dart';
import '../data/device.dart';
import '../data/models.dart';
import 'output.dart';
import 'queue.dart';

class YamPlayer extends BaseAudioHandler with ChangeNotifier {
  YamPlayer(this.output) {
    _updates = output.changes.listen((_) => _stateChanged());
    _errors = output.errors.listen((_) {
      if (!_loading && _loaded) unawaited(_retryOrFail());
    });
  }

  final Output output;
  final order = PlayOrder();
  late final StreamSubscription<void> _updates, _errors;
  YamClient? _api;
  DeviceFiles? _files;
  Profile? _profile;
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
  Song? get current => order.current;
  bool get playing => _loading ? _wantsPlay : _loaded && output.playing;
  bool get busy => _loading || output.state == ProcessingState.buffering;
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
    _api = client;
    _files = files;
    _profile = profile;
    _otherDevice = false;
    if (!restore) {
      _saved = -1;
      return;
    }
    final stored = profile.resume;
    final queueIds = ids(stored['queue']);
    final available = catalogue.resolve(queueIds);
    final index = stored['index'] as int? ?? 0;
    final before = catalogue.resolve(queueIds.take(index)).length;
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

  void updateProfile(Profile profile) {
    _profile = profile;
  }

  Future<void> detach() async {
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
    order.replace([]);
    mediaItem.add(null);
    problem = null;
    await output.stop();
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
    final state = _loading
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
    _publish();
    if (output.state == ProcessingState.completed && !_finishing) {
      _finishing = true;
      _finishEvent('finish');
      final next = order.next(automatic: true);
      if (next == null) {
        unawaited(stop().then((_) => save()));
      } else {
        order.index = next;
        unawaited(_load());
      }
      return;
    }
    if (output.playing && output.state == ProcessingState.ready) {
      _event ??= _startEvent(current!.id);
      _timer ??= Timer.periodic(const Duration(seconds: 15), (_) => save());
    } else if (!output.playing) {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<int?> _startEvent(int id) async {
    if (_api == null) return null;
    final history = _profile!.history;
    history.insert(0, id);
    if (history.length > 200) history.removeLast();
    try {
      return (await _api!.send('history/$id'))['play'];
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
          if (_revision != null) _saved = generation;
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

  Future<void> start(List<Song> songs, [int at = 0]) async {
    if (songs.isEmpty) return;
    if (songs.length > 100000) {
      throw const Failure('Queue limit is 100,000 songs.');
    }
    _skip();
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
    final id = ++_serial;
    _timer?.cancel();
    _timer = null;
    _loading = true;
    _loaded = false;
    _wantsPlay = resume;
    _finishing = false;
    if (!keepEvent) _event = null;
    problem = null;
    _initial = at;
    _announce();
    _publish();
    try {
      await output.pause();
      if (id != _serial) return;
      final cached = _files?.audio(song.id);
      final eq = _profile?.eq.enabled ?? false;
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
      _offset = _converted ? at : Duration.zero;
      final source = useFile
          ? AudioSource.file(cached.path)
          : YamSource(
              api!,
              song.id,
              convert: _converted,
              eq: eq,
              offset: _offset,
            );
      await output.open(source, _converted ? Duration.zero : at);
      if (id != _serial) return;
      _loading = false;
      _loaded = true;
      _publish();
      unawaited(save());
      if (_wantsPlay) unawaited(_begin(id));
    } catch (e) {
      if (id != _serial) return;
      _loading = false;
      await _retryOrFail(e is Failure ? e.message : null);
    }
  }

  Future<void> _begin(int id) async {
    try {
      await output.play();
    } catch (_) {
      if (id == _serial && _loaded) await _retryOrFail();
    }
  }

  Future<void> _retryOrFail([String? reason]) async {
    if (!_local && _converted && _files?.audio(current?.id ?? -1) != null) {
      message?.call('Playing the download without server EQ.');
      await _load(
        at: position,
        resume: _wantsPlay,
        keepEvent: true,
        preferFile: true,
      );
    } else if (!_converted && _api != null && !_local) {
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
    _initial = position;
    problem = text;
    unawaited(output.stop());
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
    if (_loading) {
      _publish();
      return;
    }
    if (!_loaded) return _load(at: _initial);
    unawaited(_begin(_serial));
  }

  @override
  Future<void> pause() async {
    _wantsPlay = false;
    await output.pause();
    _publish();
    unawaited(save());
  }

  @override
  Future<void> stop() async {
    ++_serial;
    _timer?.cancel();
    _timer = null;
    _event = null;
    _loaded = _loading = _wantsPlay = false;
    _initial = _offset = Duration.zero;
    await output.stop();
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
    if (_converted || !_loaded) {
      return _load(
        at: target,
        resume: playing,
        fallback: _converted,
        keepEvent: true,
      );
    }
    await output.seek(target);
    _publish();
    unawaited(save());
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
    order.setShuffle(!order.shuffled);
    notifyListeners();
  }

  void repeat() {
    order.repeat = Repeat.values[(order.repeat.index + 1) % 3];
    notifyListeners();
  }

  void add(Song song, {bool next = false}) {
    if (order.songs.length >= 100000) throw const Failure('Queue is full.');
    order.add(song, next: next);
    if (order.songs.length == 1) _announce();
    _otherDevice = false;
    notifyListeners();
    unawaited(save());
  }

  void move(int from, int to) {
    order.move(from, to);
    _otherDevice = false;
    notifyListeners();
    unawaited(save());
  }

  Future<void> remove(int index) async {
    final active = index == order.index;
    order.remove(index);
    _otherDevice = false;
    if (current == null) {
      await clear();
    } else if (active) {
      await _load(resume: playing);
    } else {
      notifyListeners();
      unawaited(save());
    }
  }

  Future<void> clear() async {
    _otherDevice = false;
    order.replace([]);
    mediaItem.add(null);
    await stop();
    unawaited(save());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _updates.cancel();
    _errors.cancel();
    super.dispose();
  }
}
