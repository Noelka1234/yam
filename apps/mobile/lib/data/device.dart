import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'client.dart';
import 'models.dart';
import 'transitions.dart';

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

  Future<bool> smartTransitions(String profileKey) async =>
      await _transitionMode(profileKey) == 'smart';

  Future<void> setSmartTransitions(String profileKey, bool enabled) =>
      _settings.setString('yam.transitions.$profileKey', enabled ? 'smart' : 'direct');

  Future<SmartPreferences> smartPreferences(String profileKey) async {
    final text = await _settings.getString('yam.smart-preferences.$profileKey');
    if (text == null) return const SmartPreferences();
    try { return SmartPreferences.parse(jsonDecode(text)); }
    catch (_) { return const SmartPreferences(); }
  }

  Future<void> setSmartPreferences(String profileKey, SmartPreferences value) =>
      _settings.setString('yam.smart-preferences.$profileKey', jsonEncode(value.toJson()));

  Future<Map<String, PairTransition>> pairTransitions(String profileKey) async {
    final text = await _settings.getString('yam.transition-pairs.$profileKey');
    if (text == null) return {};
    try {
      final values = jsonDecode(text);
      if (values is! Map) return {};
      final pairs = <String, PairTransition>{};
      for (final entry in values.entries.take(100)) {
        final key = entry.key, value = PairTransition.parse(entry.value);
        if (key is String && RegExp(r'^\d+:\d+$').hasMatch(key) && value != null) {
          pairs[key] = value;
        }
      }
      return pairs;
    } catch (_) {
      return {};
    }
  }

  Future<void> setPairTransitions(String profileKey, Map<String, PairTransition> values) =>
      _settings.setString('yam.transition-pairs.$profileKey', jsonEncode({
        for (final entry in values.entries.take(100)) entry.key: entry.value.toJson(),
      }));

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
  bool _closed = false;
  static const formats = {'mp3', 'm4a', 'flac', 'ogg', 'opus', 'wav'};
  File _file(String name) => File('${folder.path}/$name');
  File? audio(int id) => _audio[id];

  Future<void> load() async {
    if (!await folder.exists()) return;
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
  Future<Uint8List?> coverBytes(YamClient? api, String? art) async {
    final file = await cover(api, art);
    if (file == null || _closed) return null;
    try {
      final length = await file.length();
      if (length == 0 || length > 12 * 1024 * 1024) return null;
      return await file.readAsBytes();
    } catch (_) {
      // A missing or unreadable cache entry is not fatal to the library.
      return null;
    }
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
    if (file != null && await file.exists()) await file.delete();
  }

  Future<void> clear() async {
    _closed = true;
    await Future.wait(_jobs.values.toList());
    saved.clear();
    _audio.clear();
    if (await folder.exists()) await folder.delete(recursive: true);
  }
}
