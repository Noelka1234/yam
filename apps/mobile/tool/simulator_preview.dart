// Debug-only simulator entry point. Production builds use lib/main.dart.
// All tracks, covers and activity are synthetic; no credentials or real media.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:yam/data/client.dart';
import 'package:yam/data/device.dart';
import 'package:yam/data/library.dart';
import 'package:yam/data/models.dart';
import 'package:yam/main.dart';
import 'package:yam/playback/player.dart';
import 'package:yam/ui/shell.dart';

import '../test/helpers.dart';
import '../test/demo_artwork.dart';

class _DemoClient extends YamClient {
  _DemoClient() : super(Uri.parse('https://yam.example'));

  final profileData = Profile.fromJson({
    'profileKey': '0' * 32,
    'name': 'Alex',
    'theme': 'glass-dark',
    'admin': 1,
    'likes': [1, 4],
    'history': [{'track': 0}, {'track': 2}, {'track': 3}],
    'playlists': [{'id': 1, 'name': 'Train ride', 'tracks': [2, 4, 0]}],
  });
  final covers = <String, Uint8List>{};
  Catalogue collection = Catalogue([]);
  final Json mixes = {
    'day': '2026-12-27',
    'daily': [
      for (int i = 0; i < 3; i++)
        {'title': 'Daily mix 0${i + 1}', 'tracks': [i, i + 2, i + 3]},
    ],
    'mixes': [
      {'title': 'On Rotation', 'tracks': [0, 2]},
      {'title': 'Discover', 'tracks': [1, 4]},
    ],
    'moods': [
      for (final name in ['Chill', 'Workout', 'Focus'])
        {'title': name, 'tracks': [4, 2, 0]},
    ],
  };

  @override
  Future<Profile> profile() async => profileData;
  @override
  Future<Catalogue> catalogue({int size = 1000}) async => collection;
  @override
  Future<Json> get(String path) async => path == 'mixes'
      ? mixes : {'tracks': [2, 1], 'revision': 'demo'};
  @override
  Future<Json> send(String path, {String method = 'POST', Json data = const {}}) async =>
      {'play': 1, 'revision': 'demo', 'id': 2};
  @override
  Future<Uint8List> artwork(String key) async => covers[key]!;
}


Future<void> main() async {
  if (!kDebugMode) throw StateError('Simulator demo is debug-only');
  WidgetsFlutterBinding.ensureInitialized();
  // The simulator launch environment is not reliably visible to Dart on iOS.
  // Read a non-secret route request from the isolated debug app's Documents folder.
  final documents = await getApplicationDocumentsDirectory();
  final request = File('${documents.path}/yam-preview-screen.txt');
  final page = (await request.readAsString()).trim();
  if (!['home', 'playing', 'settings'].contains(page)) {
    throw StateError('Unknown preview screen: $page');
  }
  final api = _DemoClient();
  final tracks = <Song>[];
  for (int i = 0; i < 6; i++) {
    final key = '${i.toString().padLeft(64, '0')}.png';
    api.covers[key] = await demoCover(i);
    tracks.add(Song.fromJson({...tone(i).toJson(), 'art': key}));
  }
  api.collection = Catalogue(tracks);
  final files = DeviceFiles(Directory.systemTemp, api.profileData.key);
  final player = YamPlayer(TestOutput());
  final library = Library(DeviceStore(), player)
    ..loading = false
    ..api = api
    ..files = files
    ..catalogue = api.collection
    ..profile = api.profileData
    ..daily = [for (final entry in api.mixes['daily'] as List) Mix.fromJson(entry)]
    ..personal = [for (final entry in api.mixes['mixes'] as List) Mix.fromJson(entry)]
    ..moods = [for (final entry in api.mixes['moods'] as List) Mix.fromJson(entry)]
    ..server = 'https://yam.example';
  player.attach(api, files, api.profileData, library.catalogue);
  await player.start(tracks);
  runApp(YamApp(library, previewHome: yamSimulatorScreen(page)));
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(File('${documents.path}/yam-preview-ready.txt').writeAsString(page));
  });
}
