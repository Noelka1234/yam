// Debug-only simulator entry point. Production builds use lib/main.dart.
// All tracks, covers and activity are synthetic; no credentials or real media.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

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
  String? artist;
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
  Future<Json> get(String path) async {
    if (path.startsWith('artists/stats?name=')) {
      final name = Uri.parse(path).queryParameters['name']!;
      return name == artist ? artistDetailStats(name) :
          {'artist': name, 'completedPlays': 0, 'topTracks': []};
    }
    return path == 'mixes' ? mixes : {'tracks': [2, 1], 'revision': 'demo'};
  }
  @override
  Future<Json> send(String path, {String method = 'POST', Json data = const {}}) async =>
      {'play': 1, 'revision': 'demo', 'id': 2};
  @override
  Future<Uint8List> artwork(String key) async => covers[key]!;
}

Future<Uint8List> _cover(int i) async {
  const size = 512.0;
  const palettes = [
    [Color(0xff183c4d), Color(0xffd78e4d)],
    [Color(0xff462d63), Color(0xffd17c98)],
    [Color(0xff184b40), Color(0xffc7ba76)],
  ];
  final colors = palettes[i % palettes.length];
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0, 0, size, size), Paint()..shader =
    ui.Gradient.linear(Offset.zero, const Offset(size, size), colors));
  canvas.drawCircle(const Offset(330, 170), 110, Paint()..color =
    Colors.white.withValues(alpha: .36));
  for (int n = 0; n < 7; n++) {
    final path = Path()
      ..moveTo(0, 315.0 + n * 25)
      ..quadraticBezierTo(250, 155.0 + n * 35, size, 355.0 + n * 25)
      ..lineTo(size, size)..lineTo(0, size)..close();
    canvas.drawPath(path, Paint()..color = colors.first.withValues(alpha: .20));
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(512, 512);
  final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
  image.dispose();
  picture.dispose();
  return data.buffer.asUint8List();
}

Future<void> main() async {
  if (!kDebugMode) throw StateError('Simulator demo is debug-only');
  WidgetsFlutterBinding.ensureInitialized();
  // The simulator launch environment is not reliably visible to Dart on iOS.
  // Read a non-secret route request from the isolated debug app's Documents folder.
  final documents = await getApplicationDocumentsDirectory();
  final request = File('${documents.path}/yam-preview-screen.txt');
  final page = (await request.readAsString()).trim();
  if (!['home', 'playing', 'settings', 'artist'].contains(page)) {
    throw StateError('Unknown preview screen: $page');
  }
  final api = _DemoClient();
  final tracks = <Song>[];
  var songs = List<Song>.generate(6, tone);
  if (page == 'artist') {
    // CI prepares this exact, reviewed bundled image and its real attribution
    // locally from the shipped archive. The visible tracks and releases are
    // explicitly synthetic; TestOutput never plays a real recording.
    final fixture = jsonDecode(await File(
      '${documents.path}/yam-preview-artist.json',
    ).readAsString()) as Json;
    api.artist = fixture['name'] as String;
    final photo = fixture['file'] as String;
    api.covers[photo] = await File(
      '${documents.path}/yam-preview-artist.webp',
    ).readAsBytes();
    songs = artistDetailFixture(
      artist: api.artist!, portrait: photo,
      credit: Map<String, String>.from(fixture['credit'] as Map),
    );
  }
  for (int i = 0; i < songs.length; i++) {
    final key = '${i.toString().padLeft(64, '0')}.png';
    api.covers[key] = await _cover(i);
    tracks.add(Song.fromJson({...songs[i].toJson(), 'art': key}));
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
  final ready = File('${documents.path}/yam-preview-ready.txt');
  if (page == 'artist') {
    runApp(YamApp(library, previewHome: _ArtistPreview(api.artist!, ready)));
  } else {
    runApp(YamApp(library, previewHome: yamSimulatorScreen(page)));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ready.writeAsString(page));
    });
  }
}

// Preserve actual navigation chrome by opening the real artist view as a
// route above the real Shell, instead of rendering a separately mocked page.
class _ArtistPreview extends StatefulWidget {
  const _ArtistPreview(this.artist, this.ready);
  final String artist;
  final File ready;

  @override
  State<_ArtistPreview> createState() => _ArtistPreviewState();
}

class _ArtistPreviewState extends State<_ArtistPreview> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
        allowSnapshotting: false,
        builder: (_) => yamSimulatorScreen('artist', artist: widget.artist),
      )));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(widget.ready.writeAsString('artist'));
      });
    });
  }

  @override
  Widget build(BuildContext context) => yamSimulatorScreen('home');
}
