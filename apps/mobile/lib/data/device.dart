import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'client.dart';
import 'models.dart';
import 'lyrics.dart';

class DeviceStore {
  final _secure = const FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );
  final _settings = SharedPreferencesAsync();

  // One preference prevents contradictory gapless/smart switches. Existing
  // installs migrate the old bool in place without touching their profile.
  Future<String> _transitionMode(String key) async =>
      await _settings.getString('yam.transitions.$key') ??
      ((await _settings.getBool('yam.gapless.$key') ?? false) ? 'gapless' : 'direct');

  Future<bool> gapless(String profileKey) async =>
      await _transitionMode(profileKey) == 'gapless';

  Future<void> setGapless(String profileKey, bool enabled) =>
      _settings.setString('yam.transitions.$profileKey', enabled ? 'gapless' : 'direct');

  Future<Json> transitions(String key) async {
    final raw = await _settings.getString('yam.list-policies.$key');
    if (raw == null) return {};
    try {
      return jsonDecode(raw) as Json;
    } catch (_) {
      return {};
    }
  }

  Future<void> setTransitions(String key, Json data) =>
      _settings.setString('yam.list-policies.$key', jsonEncode(data));

  Future<bool> autoplay(String profileKey) async =>
      await _settings.getBool('yam.autoplay.$profileKey') ?? true;

  Future<void> setAutoplay(String profileKey, bool enabled) =>
      _settings.setBool('yam.autoplay.$profileKey', enabled);

  Future<String?> get lastServer => _settings.getString('yam.host');
  Future<void> rememberServer(Uri uri) =>
      _settings.setString('yam.host', uri.origin);

  Future<void> save(YamClient api, Profile profile) async {
    await rememberServer(api.origin);
    await _secure.write(
      key: 'yam.login',
      value: jsonEncode({
        'origin': api.origin.origin,
        'cookie': api.session,
        'name': profile.name,
        'key': profile.key,
        'theme': profile.theme,
        'expires': DateTime.now()
            .add(const Duration(days: 30))
            .millisecondsSinceEpoch,
      }),
    );
  }

  Future<Json?> restore() async {
    final raw = await _secure.read(key: 'yam.login');
    if (raw == null) return null;
    final value = jsonDecode(raw) as Json;
    final key = value['key'];
    if (key is! String || !RegExp(r'^[a-f0-9]{32}$').hasMatch(key)) {
      await forget();
      return null;
    }
    if (value['origin'] != await lastServer ||
        value['expires'] <= DateTime.now().millisecondsSinceEpoch) {
      await forget();
      await (await files(key)).clear();
      return null;
    }
    return value;
  }

  // Updating the offline appearance must not extend session expiry.
  Future<void> updateTheme(String key, String theme) async {
    final value = await restore();
    if (value == null || value['key'] != key) return;
    value['theme'] = theme;
    await _secure.write(key: 'yam.login', value: jsonEncode(value));
  }

  Future<void> forget() => _secure.delete(key: 'yam.login');

  Future<DeviceFiles> files(String key) async =>
      DeviceFiles(await getApplicationCacheDirectory(), key);
}

/// A completed, finite converted recording used only by the active player.
/// No download sidecar is published; disposal removes this private temp file.
class TemporaryConversion {
  TemporaryConversion(this.folder, this.file, this._release);
  final Directory folder;
  final File file;
  final void Function() _release;
  bool _disposed = false;
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      if (await folder.exists()) await folder.delete(recursive: true);
    } on FileSystemException {
      // The next profile cache load reaps interrupted playback conversions.
    } finally {
      _release();
    }
  }
}

/// Media stays in app-private cache, outside the cloud-backed document folder.
/// A sidecar is published last, so an interrupted download never looks playable.
class DeviceFiles {
  DeviceFiles(Directory base, String profileKey)
    : folder = Directory('${base.path}/yam-$profileKey') {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(profileKey)) {
      throw const Failure('Invalid profile');
    }
  }

  final Directory folder;
  final saved = <int, Song>{};
  final _audio = <int, File>{};
  final _jobs = <String, Future<File?>>{};
  // MemoryImage compares byte arrays by identity. Reuse hot encoded covers
  // so recycled list cells also hit Flutter's bounded decoded image cache.
  static const _byteBudget = 6 * 1024 * 1024;
  int _coverSize = 0;
  final _covers = <String, Uint8List>{};
  final _reads = <String, Future<Uint8List?>>{};
  final _conversionJobs = <MediaCancellation>{};
  final _lyricsJobs = <int, Future<TrackLyrics?>>{};
  Directory get _lyricsFolder => Directory('${folder.path}/lyrics');
  File _lyricsFile(int id) => File('${_lyricsFolder.path}/$id.json');
  Directory get _conversionFolder => Directory('${folder.path}/playback-conversion');
  // A fresh cache load may follow reconnect or refresh, including via a
  // second DeviceFiles instance for the same profile. Never reap an active
  // conversion or its currently decoded finite file in this process.
  static final _conversionLeases = <String, int>{};
  static final _conversionReaps = <String, Future<void>>{};
  bool _closed = false;
  static const formats = {'mp3', 'm4a', 'flac', 'ogg', 'opus', 'wav'};
  File _file(String name) => File('${folder.path}/$name');
  File? audio(int id) => _audio[id];

  Future<void> load() async {
    if (!await folder.exists()) return;
    // A force-killed app may have left an incomplete converted temp file.
    // These are never offline downloads and must not survive a fresh session.
    await _reapConversions();
    await for (final entity in folder.list(followLinks: false)) {
      if (entity is! File) continue;
      if (entity.path.endsWith('.part')) {
        await entity.delete();
      } else if (entity.path.endsWith('.json')) {
        try {
          final data = jsonDecode(await entity.readAsString()) as Json;
          final song = Song.fromJson(data);
          final extension = data['extension'];
          if (!formats.contains(extension)) continue;
          final file = _file('${song.id}.$extension');
          if (await file.length() != data['bytes']) continue;
          saved[song.id] = song;
          _audio[song.id] = file;
        } catch (_) {
          // A cache eviction affecting one entry should not hide other songs.
          continue;
        }
      }
    }
  }

  Future<void> _reapConversions() async {
    final root = _conversionFolder, key = _conversionFolder.path;
    if ((_conversionLeases[key] ?? 0) > 0) return;
    if (_conversionReaps.containsKey(key)) {
      await _conversionReaps[key];
      return;
    }
    final work = () async {
      try {
        if (await root.exists() && (_conversionLeases[key] ?? 0) == 0) {
          await root.delete(recursive: true);
        }
      } on FileSystemException { /* The OS may already have evicted it. */ }
    }();
    _conversionReaps[key] = work;
    try { await work; }
    finally { if (_conversionReaps[key] == work) _conversionReaps.remove(key); }
  }

  Future<File?> cover(YamClient? api, String? art) {
    if (_closed ||
        art == null ||
        !RegExp(r'^[0-9a-f]{64}\.(jpg|png|gif|webp)$').hasMatch(art)) {
      return Future.value(null);
    }
    return _jobs.putIfAbsent(
      art,
      () => _cover(api, art).whenComplete(() {
        // Removing the entry returns this same Future. Do not return it from
        // whenComplete, or the cover request waits on its own completion.
        _jobs.remove(art);
      }),
    );
  }

  Future<File?> _cover(YamClient? api, String art) async {
    try {
      final destination = _file(art);
      if (await destination.exists()) return destination;
      if (api == null) return null;
      final Uint8List bytes = await api.artwork(art);
      if (_closed) return null;
      await folder.create(recursive: true);
      final staging = _file('$art.part');
      await staging.writeAsBytes(bytes);
      if (_closed) return null;
      return await staging.rename(destination.path);
    } catch (_) {
      return null;
    }
  }

  // Reading through Dart avoids relying on platform file-backed image codecs.
  // The byte cap also applies when loading an existing cached cover.
  Future<Uint8List?> coverBytes(YamClient? api, String? art) {
    if (_closed || art == null) return Future.value(null);
    final hit = _covers.remove(art);
    if (hit != null) {
      _covers[art] = hit;
      return Future.value(hit);
    }
    return _reads.putIfAbsent(art, () => _readCover(api, art).whenComplete(() {
      _reads.remove(art);
    }));
  }

  Future<Uint8List?> _readCover(YamClient? api, String art) async {
    final file = await cover(api, art);
    if (file == null || _closed) return null;
    try {
      final length = await file.length();
      if (length == 0 || length > 12 * 1024 * 1024) return null;
      final bytes = await file.readAsBytes();
      if (_closed) return null;
      if (bytes.length <= _byteBudget) {
        while (_coverSize + bytes.length > _byteBudget) {
          _coverSize -= _covers.remove(_covers.keys.first)!.length;
        }
        _covers[art] = bytes;
        _coverSize += bytes.length;
      }
      return bytes;
    } catch (_) {
      // A missing or unreadable cache entry is not fatal to the library.
      return null;
    }
  }

  /// Materialize the existing, authenticated linear MP3 conversion into a
  /// bounded private file before handing it to the native decoder. Unknown
  /// length chunked audio and the StreamAudioSource proxy cannot provide a
  /// reliable end/seek map on some Android extractors.
  Future<TemporaryConversion> convertForPlayback(
    YamClient api, Song song, {
    required bool eq,
    required MediaCancellation cancellation,
    int maxBytes = 64 * 1024 * 1024,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    if (_closed) throw const Failure('Signed out.');
    // Existing server conversion is 192 kbps. Avoid waiting for a clearly
    // oversize song; retain a minute of tolerance for imprecise tags and
    // enforce the actual transferred byte limit independently below.
    if (song.duration.inSeconds > maxBytes ~/ 24000 + 60) {
      throw const Failure('This track is too long for temporary converted playback.');
    }
    _conversionJobs.add(cancellation);
    final leaseKey = _conversionFolder.path;
    _conversionLeases.update(leaseKey, (count) => count + 1, ifAbsent: () => 1);
    void release() {
      final count = _conversionLeases[leaseKey] ?? 0;
      if (count <= 1) {
        _conversionLeases.remove(leaseKey);
      } else {
        _conversionLeases[leaseKey] = count - 1;
      }
    }
    final deadline = Timer(timeout, () => cancellation.cancel('Audio conversion timed out.'));
    Directory? staging;
    RandomAccessFile? sink;
    StreamIterator<List<int>>? iterator;
    bool complete = false;
    try {
      cancellation.check();
      // A stale-cache reap already in progress must finish before this job
      // creates a new file under the same root.
      await _conversionReaps[leaseKey];
      cancellation.check();
      await _conversionFolder.create(recursive: true);
      cancellation.check();
      staging = await _conversionFolder.createTemp('run-');
      final part = File('${staging.path}/audio.part');
      final ready = File('${staging.path}/audio.mp3');
      // Generate the complete song from zero, not the remaining tail.
      // Subsequent seeks use a genuine local seekable file, with zero offset.
      final pending = api.stream(song.id, mp3: true, eq: eq,
        offset: Duration.zero, cancellation: cancellation).then((response) async {
        if (cancellation.cancelled) {
          await response.listen((_) {}).cancel();
          cancellation.check();
        }
        return response;
      });
      final response = await cancellation.race(pending);
      iterator = StreamIterator(response.timeout(const Duration(seconds: 35)));
      final reader = iterator;
      cancellation.onCancel(() => unawaited(reader.cancel().catchError((Object _) {})));
      cancellation.check();
      final length = response.contentLength;
      final encoding = response.headers.value(HttpHeaders.contentEncodingHeader);
      if (response.statusCode != 200 || response.headers.contentType?.mimeType != 'audio/mpeg' ||
          (encoding != null && encoding.toLowerCase() != 'identity') ||
          response.compressionState == HttpClientResponseCompressionState.decompressed) {
        throw const Failure('The server did not send a complete MP3 conversion.');
      }
      if (length > maxBytes) throw const Failure('Converted audio exceeds the temporary playback size limit.');
      sink = await part.open(mode: FileMode.writeOnly);
      int count = 0;
      while (await reader.moveNext()) {
        cancellation.check();
        if (_closed) throw const Failure('Signed out.');
        final chunk = reader.current;
        count += chunk.length;
        if (count > maxBytes) throw const Failure('Converted audio exceeds the temporary playback size limit.');
        // Backpressure keeps memory bounded; never buffer the track in Dart.
        await sink.writeFrom(chunk);
      }
      cancellation.check();
      if (_closed || count == 0 || (length >= 0 && length != count)) {
        throw const Failure('Incomplete converted audio. Try again.');
      }
      await sink.flush();
      await sink.close();
      sink = null;
      await part.rename(ready.path);
      cancellation.check();
      complete = true;
      return TemporaryConversion(staging, ready, release);
    } catch (error) {
      cancellation.check();
      rethrow;
    } finally {
      deadline.cancel();
      cancellation.onCancel(null);
      _conversionJobs.remove(cancellation);
      try { await iterator?.cancel(); } catch (_) {}
      try { await sink?.close(); } catch (_) {}
      if (!complete) {
        if (staging != null) {
          try { await staging.delete(recursive: true); } on FileSystemException { /* Reaped at next profile load. */ }
        }
        release();
      }
    }
  }

  Future<TrackLyrics?> lyrics(YamClient? api, Song song) {
    if (_closed || !saved.containsKey(song.id)) return Future.value(null);
    if (api == null) return _readLyrics(song);
    return _lyricsJobs.putIfAbsent(song.id, () => _fetchLyrics(api, song).whenComplete(() {
      _lyricsJobs.remove(song.id);
    }));
  }

  bool _sameDownloaded(Song song) {
    final current = saved[song.id];
    return !_closed && current != null && current.title == song.title &&
        current.artist == song.artist && current.album == song.album &&
        current.duration == song.duration;
  }

  Future<TrackLyrics?> _readLyrics(Song song) async {
    if (!_sameDownloaded(song)) return null;
    try {
      final file = _lyricsFile(song.id);
      if (!await file.exists() || await file.length() > TrackLyrics.maxCacheBytes) return null;
      final data = jsonDecode(await file.readAsString()) as Json;
      if (!_sameDownloaded(song) || data['title'] != song.title || data['artist'] != song.artist ||
          data['album'] != song.album || data['duration'] != song.duration.inMilliseconds) {
        return null;
      }
      return TrackLyrics.fromJson(data['lyrics'] as Json);
    } catch (_) {
      return null;
    }
  }

  Future<TrackLyrics?> _fetchLyrics(YamClient api, Song song) async {
    final data = TrackLyrics.fromJson(await api.get('lyrics/${song.id}'));
    if (!_sameDownloaded(song)) return null;
    // Lyrics are optional. A cache or disk failure never breaks audio.
    final encoded = jsonEncode({'title': song.title, 'artist': song.artist,
      'album': song.album, 'duration': song.duration.inMilliseconds, 'lyrics': data.toJson()});
    final staging = File('${_lyricsFile(song.id).path}.part');
    try {
      if (utf8.encode(encoded).length <= TrackLyrics.maxCacheBytes) {
        await _lyricsFolder.create(recursive: true);
        if (_sameDownloaded(song)) {
          await staging.writeAsString(encoded);
          if (_sameDownloaded(song)) await staging.rename(_lyricsFile(song.id).path);
        }
      }
    } catch (_) {
      // Return the valid lyrics even when optional offline storage fails.
    } finally {
      try { if (await staging.exists()) await staging.delete(); } catch (_) {}
    }
    return _sameDownloaded(song) ? data : null;
  }

  Future<void> download(
    YamClient api,
    Song song, {
    required bool convert,
    required void Function(double?) progress,
  }) async {
    if (_closed) throw const Failure('Signed out.');
    final ext = convert ? 'mp3' : song.format;
    if (!formats.contains(ext)) throw const Failure('Unsupported file format.');
    await folder.create(recursive: true);
    final staging = _file('${song.id}.audio.part');
    final sidecar = _file('${song.id}.json.part');
    try {
      final response = await api.stream(song.id, mp3: convert);
      if (response.statusCode != 200 ||
          response.headers.contentType?.primaryType != 'audio') {
        await response.drain<void>();
        throw const Failure('The server did not send a complete song.');
      }
      final total = response.contentLength;
      int count = 0;
      final sink = staging.openWrite();
      try {
        await sink.addStream(
          response.timeout(const Duration(seconds: 35)).map((bytes) {
            if (_closed) throw const Failure('Signed out.');
            count += bytes.length;
            progress(total > 0 ? count / total : null);
            return bytes;
          }),
        );
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (_closed || count == 0 || (total >= 0 && total != count)) {
        throw const Failure('Download incomplete. Try again.');
      }
      await sidecar.writeAsString(
        jsonEncode({...song.toJson(), 'extension': ext, 'bytes': count}),
      );
      final file = await staging.rename(_file('${song.id}.$ext').path);
      await sidecar.rename(_file('${song.id}.json').path);
      if (_closed) return;
      saved[song.id] = song;
      _audio[song.id] = file;
      unawaited(cover(api, song.art));
      unawaited(lyrics(api, song).catchError((Object _) => null));
    } finally {
      if (await staging.exists()) await staging.delete();
      if (await sidecar.exists()) await sidecar.delete();
    }
  }

  Future<void> remove(int id) async {
    final json = _file('$id.json');
    if (await json.exists()) await json.delete();
    final file = _audio.remove(id);
    saved.remove(id);
    try { await _lyricsJobs[id]; } catch (_) {}
    final lyric = _lyricsFile(id);
    if (await lyric.exists()) await lyric.delete();
    if (file != null && await file.exists()) await file.delete();
  }

  Future<void> clear() async {
    _closed = true;
    _covers.clear();
    _coverSize = 0;
    for (final job in _conversionJobs.toList()) { job.cancel('Signed out.'); }
    await Future.wait(_jobs.values.toList());
    await Future.wait(_lyricsJobs.values.toList().map((job) => job.catchError((Object _) => null)));
    saved.clear();
    _audio.clear();
    if (await folder.exists()) await folder.delete(recursive: true);
  }
}
