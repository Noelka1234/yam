import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../playback/output.dart';
import '../playback/player.dart';
import 'client.dart';
import 'device.dart';
import 'models.dart';
import 'lyrics.dart';
import 'transitions.dart';
import 'presence.dart';

String describeFailure(Object error) => switch (error) {
  Failure e => e.message,
  FileSystemException _ => 'Check available space on this device.',
  TimeoutException _ => 'Server timed out. Check the connection and retry.',
  IOException _ => 'The server connection was interrupted.',
  _ => 'Could not complete the request. Check the server and try again.',
};

const timedMixMoods = <String, String>{
  'auto': 'For me', 'chill': 'Chill', 'focus': 'Focus', 'workout': 'Workout',
};

/// An immutable preview bound to one signed-in profile and server.
class TimedMixPlan {
  TimedMixPlan._(this._client, this._profile, this._epoch, this.minutes,
      this.mood, Iterable<Song> songs, this.duration)
      : songs = List.unmodifiable(songs);
  final YamClient _client;
  final String _profile;
  final int _epoch, minutes;
  final String mood;
  final List<Song> songs;
  final Duration duration;
  List<int> get tracks => List.unmodifiable(songs.map((song) => song.id));
}

class Library extends ChangeNotifier {
  Library(this.device, this.player) {
    player.transitionWaveform = waveform;
    player.storePolicies = (key, data) {
      _policyWrites = _policyWrites.then((_) async {
        try {
          await device.setTransitions(key, data);
        } catch (_) {
          if (profile?.key == key) show('Transitions apply until the app closes.');
        }
      });
      return _policyWrites;
    };
  }

  final DeviceStore device;
  final YamPlayer player;
  YamClient? api;
  DeviceFiles? files;
  Profile? profile;
  Catalogue catalogue = Catalogue([]);
  List<Mix> daily = [], personal = [], moods = [];
  Map<int, double?> downloads = {};
  final _pending = <Song>[];
  String? error, previewTheme;
  int _themeRevision = 0;
  Future<void> _themeWrites = Future.value();
  bool savingAppearance = false;
  String get appearance => previewTheme ?? profile?.theme ?? 'glass';
  String server = '';
  Json? status;
  bool loading = true, offline = false, refreshing = false;
  bool _exiting = false, _downloading = false;
  int _epoch = 0;
  Json? _session;
  Json? scan;
  Timer? _monitor;
  PlaybackPresence? _presence;
  String? remotePresence;

  void _startPresence(YamClient client) {
    _stopPresence();
    final label = Platform.isAndroid ? 'Android' : Platform.isIOS ? 'iPhone' : 'Desktop';
    _presence = PlaybackPresence(
      label: label,
      send: (data) => client.send('presence', method: 'PUT', data: data),
      snapshot: () {
        final state = player.presenceState, song = player.current;
        if (state == 'idle' || song == null) return {'state': 'idle'};
        return {
          'state': state, 'track': song.id,
          'position': player.position.inMilliseconds.clamp(0, song.duration.inMilliseconds) / 1000,
        };
      },
      show: (text) {
        if (api == client && !_exiting && remotePresence != text) {
          remotePresence = text;
          notifyListeners();
        }
      },
    );
    player.addListener(_presenceChanged);
    _presence!.start();
  }

  void _presenceChanged() => _presence?.changed();
  void _stopPresence() {
    player.removeListener(_presenceChanged);
    _presence?.stop();
    _presence = null;
    remotePresence = null;
  }

  void refreshPresence() {
    final active = _presence;
    if (active != null) unawaited(active.refresh());
  }
  String? _day;
  final _waveforms = <String, (DateTime, WaveformEnvelope)>{};
  final _waveformJobs = <String, Future<WaveformEnvelope?>>{};
  Future<void> _policyWrites = Future.value();

  Future<WaveformEnvelope?> waveform(Song song, String edge, String profileKey) async {
    if (profile?.key != profileKey || !const ['intro', 'outro'].contains(edge)) return null;
    final key = '$profileKey:${song.id}:${song.duration.inMilliseconds}:$edge';
    final cached = _waveforms[key];
    if (cached != null && (offline || DateTime.now().difference(cached.$1) < const Duration(minutes: 5))) {
      return cached.$2;
    }
    final client = api;
    if (client == null || offline) return null;
    if (_waveformJobs.containsKey(key)) return _waveformJobs[key];
    final epoch = _epoch;
    final work = () async {
      try {
        final raw = await client.get('waveform/${song.id}?edge=$edge');
        final data = WaveformEnvelope.parse(raw, edge);
        if (data == null || epoch != _epoch || profile?.key != profileKey || api != client) return null;
        if (_waveforms.length >= 24) _waveforms.remove(_waveforms.keys.first);
        _waveforms[key] = (DateTime.now(), data);
        return data;
      } catch (_) {
        return null;
      }
    }();
    _waveformJobs[key] = work;
    try {
      return await work;
    } finally {
      if (_waveformJobs[key] == work) _waveformJobs.remove(key);
    }
  }

  Future<bool> saveTransitions(String key, String? scope, TransitionPolicy value) async {
    if (profile?.key != key) throw const Failure('Profile changed. Reopen the editor.');
    final ready = player.applyPolicy(scope, value);
    await player.persistPolicies();
    notifyListeners();
    return ready;
  }

  void Function(String message)? message;

  void show(String text) => message?.call(text);
  List<Song> get saved => files?.saved.values.toList() ?? [];
  bool has(Song song) => files?.saved.containsKey(song.id) ?? false;
  bool get connected => profile != null;
  Profile get user => profile!;
  YamClient get online {
    if (api == null || offline) {
      throw const Failure('Reconnect to your server first.');
    }
    return api!;
  }

  Future<void> guard(Future<void> Function() perform) async {
    try {
      await perform();
    } catch (e) {
      show(describeFailure(e));
    }
  }

  Future<void> initialize() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      server = await device.lastServer ?? '';
      _session = await device.restore();
      if (_session != null) await reconnect();
    } catch (e) {
      error = describeFailure(e);
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> inspect(Uri uri) async {
    error = null;
    api?.close();
    status = null;
    api = YamClient(uri);
    final info = await api!.inspect();
    await device.rememberServer(uri);
    status = info;
    server = uri.origin;
    notifyListeners();
  }

  void changeAddress() {
    api?.close();
    api = null;
    error = null;
    status = null;
    notifyListeners();
  }

  Future<void> login(String name, String password, String key) async {
    final client = online;
    await client.signIn(
      name: name,
      password: password,
      key: key,
      setup: status!['setup'],
    );
    final listener = await client.profile();
    await device.save(client, listener);
    _session = await device.restore();
    final onDevice = await device.files(listener.key);
    await onDevice.load();
    await _connect(client, listener, onDevice);
  }

  Future<void> reconnect() async {
    final data = _session;
    if (data == null || _exiting) return;
    final id = _epoch;
    final store = files ?? await device.files(data['key']);
    if (files == null) await store.load();
    final client = YamClient(
      serverOrigin(data['origin']),
      session: data['cookie'],
      profileKey: data['key'],
    );
    try {
      final listener = await client.profile();
      if (id != _epoch) {
        client.close();
        return;
      }
      await _connect(client, listener, store);
    } catch (e) {
      client.close();
      if (id != _epoch) return;
      if (e is Failure && (e.status == 401 || e.status == 409)) {
        await device.forget();
        await store.clear();
        _session = null;
        if (connected) await logout(expired: true);
        throw const Failure('Your session expired. Sign in again.');
      }
      if (connected) rethrow;
      if (store.saved.isEmpty) rethrow;
      files = store;
      api = null;
      offline = true;
      profile = Profile.fromJson({
        'name': data['name'],
        'profileKey': data['key'],
        'theme': data['theme'],
      });
      catalogue = Catalogue(store.saved.values);
      player.attach(null, store, user, catalogue);
      await _restoreGapless(user.key);
      await _restoreAutoplay(user.key);
      notifyListeners();
    }
  }

  Future<void> _connect(
    YamClient client,
    Profile listener,
    DeviceFiles store,
  ) async {
    final id = _epoch;
    final (library, results, check) = await (
      client.catalogue(),
      client.get('mixes'),
      client.get('scan'),
    ).wait;
    if (id != _epoch) {
      client.close();
      return;
    }
    final restore = !connected;
    api = client;
    files = store;
    offline = false;
    profile = listener;
    status = null;
    error = null;
    catalogue = library;
    scan = check;
    _setMixes(results);
    client.expired = () {
      if (_epoch == id && !_exiting) unawaited(logout(expired: true));
    };
    player.attach(client, store, listener, catalogue, restore: restore);
    if (restore) {
      await _restoreGapless(listener.key);
      await _restoreAutoplay(listener.key);
    }
    _monitor?.cancel();
    _monitor = Timer.periodic(const Duration(seconds: 30), (_) => _poll());
    _startPresence(client);
    notifyListeners();
  }

  Future<void> _poll() async {
    final client = api;
    if (!connected || refreshing || client == null || _exiting) return;
    try {
      final next = await client.get('scan');
      if (client != api) return;
      final day = DateTime.now().toUtc().toIso8601String().substring(0, 10);
      final previous = scan;
      scan = next;
      if (next['scanning'] != true &&
          (previous?['revision'] != next['revision'] &&
                  (next['changed'] != 0 ||
                      next['revision'] != previous?['revision'] + 1) ||
              previous?['analysis']?['revision'] !=
                  next['analysis']?['revision'] ||
              day != _day)) {
        await refresh();
      } else {
        notifyListeners();
      }
    } catch (_) {
      /* A background poll must not interrupt playback. */
    }
  }

  void _setMixes(Json json) {
    List<Mix> read(String group) => [
      for (final m in json[group] ?? [])
        if ((m['tracks'] as List).isNotEmpty) Mix.fromJson(m),
    ];
    _day = json['day'];
    daily = read('daily');
    personal = read('mixes');
    moods = read('moods');
  }

  Future<void> refresh({bool all = true}) async {
    if (refreshing || !connected) return;
    refreshing = true;
    final id = _epoch;
    notifyListeners();
    try {
      if (offline) return await reconnect();
      final client = online;
      final themeRevision = _themeRevision;
      final (latest, results, updated) = await (
        client.profile(),
        client.get('mixes'),
        all ? client.catalogue() : Future.value(catalogue),
      ).wait;
      if (id != _epoch || api != client) return;
      catalogue = updated;
      _setMixes(results);
      final eqChanged =
          user.eq.enabled != latest.eq.enabled ||
          !listEquals(user.eq.bands, latest.eq.bands);
      if (savingAppearance || themeRevision != _themeRevision) latest.theme = user.theme;
      profile = latest;
      player.updateProfile(latest, catalogue: updated);
      if (eqChanged) await player.applyEq();
    } finally {
      refreshing = false;
      notifyListeners();
    }
  }

  int tasteRevision = 0;

  Future<void> tasteChanged() async {
    tasteRevision++;
    notifyListeners();
    await refresh(all: false);
    player.djFeedback();
  }

  Future<List<Song>> radio(Song song) async {
    final mix = await online.get('radio/${song.id}');
    final tracks = catalogue.resolve(ids(mix['tracks']));
    if (tracks.isEmpty) {
      throw const Failure('No matching songs in this library yet.');
    }
    return tracks;
  }

  Future<void> like(Song song) async {
    final listener = user;
    final id = song.id;
    final liked = listener.likes.contains(id);
    await online.send('likes/$id', method: liked ? 'DELETE' : 'PUT');
    liked ? listener.likes.remove(id) : listener.likes.add(id);
    notifyListeners();
    if (profile == listener) player.djFeedback();
  }

  void preview(String? value) {
    previewTheme = value;
    notifyListeners();
  }

  Future<void> setTheme(String theme) async {
    final client = online, key = user.key, epoch = _epoch;
    final revision = ++_themeRevision;
    previewTheme = theme;
    savingAppearance = true;
    notifyListeners();
    bool valid() => _epoch == epoch && profile?.key == key && api == client;
    final write = _themeWrites.then((_) async {
      if (!valid()) return;
      await client.send('me', method: 'PUT', data: {'theme': theme});
      if (!valid()) return;
      user.theme = theme;
      if (_session != null) {
        _session!['theme'] = theme;
        try {
          await device.updateTheme(key, theme);
        } catch (_) {
          show('Appearance saved on your server; offline preference could not be updated.');
        }
      }
    });
    _themeWrites = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    try {
      await write;
    } finally {
      if (valid() && revision == _themeRevision) {
        previewTheme = null;
        savingAppearance = false;
        notifyListeners();
      }
    }
  }

  Future<void> _restoreAutoplay(String key) async {
    try {
      final enabled = await device.autoplay(key);
      if (profile?.key == key) player.setAutoplay(enabled);
    } catch (_) {}
  }

  Future<void> setAutoplay(bool enabled) async {
    final key = user.key;
    player.setAutoplay(enabled);
    try {
      await device.setAutoplay(key, enabled);
    } catch (_) {
      show('Autoplay preference applies until the app closes.');
    }
  }

  Future<void> _restoreGapless(String key) async {
    try {
      final enabled = await device.gapless(key);
      if (profile?.key == key) player.setGapless(enabled);
      if (player.supportsSmartTransitions) {
        await _policyWrites;
        player.restorePolicies(key, await device.transitions(key));
      }
    } catch (_) {
      // Unavailable device settings must not prevent login or offline play.
    }
  }

  Future<void> setGapless(bool enabled) async {
    final key = user.key;
    player.setGapless(enabled);
    try {
      await device.setGapless(key, enabled);
    } catch (_) {
      show('Playback preference applies until the app closes.');
    }
  }

  Future<void> equalizer(CurveSettings eq) async {
    await online.send('me', method: 'PUT', data: {'eq': eq.toJson()});
    user.eq = eq;
    notifyListeners();
    await player.applyEq();
  }

  bool _validTimedContext(YamClient client, String key, int epoch) =>
      !_exiting && !offline && api == client && profile?.key == key && _epoch == epoch;

  Future<TimedMixPlan> previewTimedMix(int minutes, String mood) async {
    if (minutes < 1 || minutes > 120 || !timedMixMoods.containsKey(mood)) {
      throw const Failure('Choose 1 to 120 whole minutes and a mood.');
    }
    final client = online, key = user.key, epoch = _epoch;
    final result = await client.send('mixes/timed', data: {'minutes': minutes, 'mood': mood});
    if (!_validTimedContext(client, key, epoch)) {
      throw const Failure('Profile changed. Preview the mix again.');
    }
    final raw = result['tracks'], duration = result['duration'];
    if (raw is! List || raw.length > 256 || raw.any((id) => id is! int || id <= 0) ||
        raw.toSet().length != raw.length || duration is! num || !duration.isFinite ||
        duration < 0 || duration > minutes * 60) {
      throw const Failure('Invalid timed-mix response. Preview again.');
    }
    final songs = catalogue.resolve(raw.cast<int>());
    if (songs.length != raw.length) {
      throw const Failure('Your library changed. Refresh and preview again.');
    }
    if (songs.isEmpty) {
      throw Failure(mood == 'auto'
          ? 'No whole songs fit. Try a longer time.'
          : 'No analyzed songs fit. Try For me or a longer time.');
    }
    final total = songs.fold<Duration>(Duration.zero, (sum, song) => sum + song.duration);
    if (songs.any((song) => song.duration <= Duration.zero) ||
        (total.inMilliseconds - seconds(duration).inMilliseconds).abs() > songs.length ||
        total.inMilliseconds > minutes * 60000 + songs.length) {
      throw const Failure('Your library changed. Refresh and preview again.');
    }
    return TimedMixPlan._(client, key, epoch, minutes, mood, songs, seconds(duration));
  }

  Future<Playlist> saveTimedMix(TimedMixPlan plan, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 60) {
      throw const Failure('Use a playlist name of 1 to 60 characters.');
    }
    if (!_validTimedContext(plan._client, plan._profile, plan._epoch)) {
      throw const Failure('Profile changed. Preview the mix again.');
    }
    final current = catalogue.resolve(plan.tracks);
    if (current.length != plan.songs.length || current.indexed.any((entry) {
      final old = plan.songs[entry.$1], song = entry.$2;
      return old.id != song.id || old.duration != song.duration || old.title != song.title ||
          old.artist != song.artist || old.album != song.album;
    })) {
      throw const Failure('Your library changed. Refresh and preview again.');
    }
    // One atomic request saves exactly the confirmed order. Never retry a
    // potentially committed write automatically after a connection loss.
    final result = await plan._client.send('playlists',
        data: {'name': trimmed, 'tracks': plan.tracks});
    final id = result['id'];
    if (!_validTimedContext(plan._client, plan._profile, plan._epoch)) {
      throw const Failure('Profile changed. Check the original profile’s playlists.');
    }
    if (id is! int || id <= 0) {
      throw const Failure('Check your playlists before attempting to save again.');
    }
    final list = Playlist.fromJson({'id': id, 'name': trimmed, 'tracks': plan.tracks});
    if (!user.lists.any((existing) => existing.id == id)) user.lists.add(list);
    notifyListeners();
    return list;
  }

  Future<Playlist> create(String name) async {
    final result = await online.send('playlists', data: {'name': name.trim()});
    final list = Playlist.fromJson({'id': result['id'], 'name': name.trim()});
    user.lists.add(list);
    notifyListeners();
    return list;
  }

  Future<void> updateList(Playlist list, {String? name}) async {
    await online.send(
      'playlists/${list.id}',
      method: name == null ? 'DELETE' : 'PUT',
      data: {'name': ?name},
    );
    if (name == null) {
      user.lists.removeWhere((p) => p.id == list.id);
    } else {
      list.name = name.trim();
    }
    notifyListeners();
  }

  Future<void> entry(Playlist list, Song song, {bool remove = false}) async {
    await online.send(
      'playlists/${list.id}/tracks/${song.id}',
      method: remove ? 'DELETE' : 'PUT',
    );
    if (remove) {
      list.tracks.remove(song.id);
    } else if (!list.tracks.contains(song.id)) {
      list.tracks.add(song.id);
    }
    notifyListeners();
  }

  void download(Iterable<Song> songs) {
    if (offline) return;
    for (final song in songs) {
      if (has(song) || downloads.containsKey(song.id)) continue;
      _pending.add(song);
      downloads[song.id] = null;
    }
    notifyListeners();
    if (!_downloading) unawaited(_drain());
  }

  void cancelPending() {
    for (final song in _pending) {
      downloads.remove(song.id);
    }
    _pending.clear();
    notifyListeners();
  }

  Future<void> _drain() async {
    _downloading = true;
    final id = _epoch;
    while (_pending.isNotEmpty && id == _epoch) {
      final song = _pending.removeAt(0);
      var last = DateTime(0);
      try {
        await files!.download(
          online,
          song,
          convert: requiresMP3(song),
          progress: (fraction) {
            if (_epoch != id ||
                DateTime.now().difference(last).inMilliseconds < 350) {
              return;
            }
            last = DateTime.now();
            downloads[song.id] = fraction;
            notifyListeners();
          },
        );
      } catch (e) {
        if (id == _epoch) {
          show('Could not download ${song.title}. ${describeFailure(e)}');
          if (e is FileSystemException) cancelPending();
        }
      } finally {
        if (id == _epoch) {
          downloads.remove(song.id);
          notifyListeners();
        }
      }
    }
    if (id == _epoch) _downloading = false;
  }

  Future<TrackLyrics?> lyrics(Song song) async {
    final epoch = _epoch, key = user.key, client = api, store = files;
    TrackLyrics? data;
    if (offline) {
      data = await store?.lyrics(null, song);
    } else {
      final onlineClient = online;
      if (store != null && has(song)) {
        // Refresh from the local server when possible; a cached snapshot
        // remains available if the network is interrupted.
        try { data = await store.lyrics(onlineClient, song); }
        catch (_) { data = await store.lyrics(null, song); if (data == null) rethrow; }
      } else {
        data = TrackLyrics.fromJson(await onlineClient.get('lyrics/${song.id}'));
      }
    }
    if (_epoch != epoch || profile?.key != key || api != client) {
      throw const Failure('Profile changed.');
    }
    return data;
  }

  Future<void> removeDownload(Song song) async {
    await files!.remove(song.id);
    if (offline) catalogue = Catalogue(saved);
    notifyListeners();
  }

  Future<void> logout({bool expired = false}) async {
    if (_exiting) return;
    _exiting = true;
    _monitor?.cancel();
    _stopPresence();
    _epoch++;
    final old = api;
    old?.expired = null;
    if (!expired && old != null) {
      try {
        await player.save().timeout(const Duration(seconds: 3));
        await old.send('logout').timeout(const Duration(seconds: 5));
      } catch (_) {
        show(
          'Signed out here. Revoke this session from the web player when your server is available.',
        );
      }
    }
    old?.close();
    await player.detach();
    try {
      await device.forget();
      await files?.clear();
    } finally {
      _pending.clear();
      _waveforms.clear();
      _waveformJobs.clear();
      downloads.clear();
      _downloading = false;
      _session = null;
      api = null;
      profile = null;
      previewTheme = null;
      savingAppearance = false;
      _themeRevision++;
      status = null;
      files = null;
      offline = false;
      scan = null;
      catalogue = Catalogue([]);
      daily = [];
      personal = [];
      moods = [];
      error = expired ? 'Your session expired. Sign in again.' : null;
      _exiting = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    player.storePolicies = null;
    player.transitionWaveform = null;
    _stopPresence();
    _monitor?.cancel();
    api?.close();
    super.dispose();
  }
}
