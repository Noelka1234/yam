import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:cupertino_ui/cupertino_ui.dart' as cupertino;
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yam/data/client.dart';
import 'package:yam/data/device.dart';
import 'package:yam/data/library.dart';
import 'package:yam/data/models.dart';
import 'package:yam/main.dart';
import 'package:yam/ui/design.dart';
import 'package:yam/ui/shell.dart';
import 'package:yam/playback/player.dart';
import 'package:yam/data/transitions.dart';
import 'package:yam/playback/output.dart';
import 'package:just_audio/just_audio.dart' show AudioSource;

import 'helpers.dart';
import 'demo_artwork.dart';

class _LocalStore extends Fake implements DeviceStore {
  @override
  Future<void> forget() async {}
  @override
  Future<void> setTransitions(String key, Json data) async {}
  bool rememberedAutoplay = true;
  @override
  Future<void> setAutoplay(String profileKey, bool enabled) async {
    rememberedAutoplay = enabled;
  }
  bool rememberedGapless = false;
  @override
  Future<void> setGapless(String profileKey, bool enabled) async {
    rememberedGapless = enabled;
  }
}

class _Files extends DeviceFiles {
  _Files(String key, {this.demoArtwork = false, this.customArtwork = const {}})
    : super(Directory.systemTemp, key);
  final bool demoArtwork;
  final Map<String, Uint8List> customArtwork;
  @override
  Future<Uint8List?> coverBytes(YamClient? api, String? art) async =>
      customArtwork[art] ?? (demoArtwork && art != null
      ? base64Decode(
          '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',
        )
      : null);
  @override
  Future<void> clear() async {
    saved.clear();
  }
}

class _Client extends YamClient {
  _Client() : super(Uri.parse('https://yam.example'));
  final person = Profile.fromJson({
    'profileKey': '0' * 32,
    'name': 'Alex',
    'theme': 'paper',
    'admin': 1,
    'likes': [1, 4],
    'history': [
      {'track': 0},
      {'track': 2},
      {'track': 3},
    ],
    'playlists': [
      {
        'id': 1,
        'name': 'Train ride',
        'tracks': [2, 4, 0],
      },
    ],
  });
  final collection = Catalogue(List.generate(6, tone));
  final djRequests = <Json>[];
  final timedRequests = <Json>[];
  final playlistPosts = <Json>[];
  Json timedResult = {'tracks': [2, 1], 'duration': 328.8};
  final mixes = {
    'day': '2026-12-26',
    'daily': [
      for (int i = 0; i < 3; i++)
        {
          'title': 'Daily mix 0${i + 1}',
          'tracks': [i, i + 2, i + 3],
        },
    ],
    'mixes': [
      {
        'title': 'On Rotation',
        'tracks': [0, 2],
      },
      {
        'title': 'Discover',
        'tracks': [1, 4],
      },
    ],
    'moods': [
      for (final name in ['Chill', 'Workout', 'Focus'])
        {
          'title': name,
          'tracks': [4, 2, 0],
        },
    ],
  };
  @override
  Future<Profile> profile() async => person;
  @override
  Future<Catalogue> catalogue({int size = 1000}) async => collection;
  @override
  Future<Json> get(String path) async {
    if (path.startsWith('artists/stats?name=')) {
      final name = Uri.parse(path).queryParameters['name']!;
      return {'artist': name, 'completedPlays': 0, 'topTracks': []};
    }
    if (path == 'lyrics/0') {
      return {'synced': true, 'lines': [
        {'time_ms': 1000, 'text': 'Diagnostic alpha'},
        {'time_ms': 3000, 'text': 'Diagnostic beta'},
        {'time_ms': 7000, 'text': 'Diagnostic gamma'},
      ]};
    }
    if (path == 'lyrics/2') {
      return {'synced': false, 'lines': [{'text': 'Untimed diagnostic text'}]};
    }
    if (path == 'mixes') {
      return mixes;
    }
    if (path.startsWith('replay?days=')) {
      final period = path.endsWith('30') ? 30 : 7;
      return {
        'period': period, 'from': period == 30 ? '2026-11-28' : '2026-12-21',
        'through': '2026-12-27', 'previousFrom': '2026-12-14',
        'previousThrough': '2026-12-20', 'plays': period == 30 ? 3 : 2,
        'previousPlays': 1, 'uniqueTracks': 1, 'uniqueArtists': 1,
        'activeDays': 1, 'finished': 1, 'skipped': 0, 'unknown': 1,
        'days': [
          for (int i = 0; i < period; i++)
            {'date': '2026-12-27', 'plays': i == period - 1 ? 2 : 0},
        ],
        'topTracks': [
          {'id': 1, 'title': 'Echoes', 'artist': 'Marin', 'plays': 2, 'available': true},
        ],
        'topArtists': [
          {'name': 'Marin', 'plays': 2},
        ],
        'genres': [
          {'name': 'Jazz', 'plays': 2, 'previousPlays': 1},
        ],
        'rediscover': [
          {'id': 2, 'title': 'Still Water', 'artist': 'The Relays', 'lastPlayed': '2026-10-28'},
        ],
      };
    }
    return {'tracks': [2, 1]};
  }
  @override
  Future<Json> send(
    String path, {
    String method = 'POST',
    Json data = const {},
  }) async {
    if (path == 'mixes/timed') {
      timedRequests.add(data);
      return timedResult;
    }
    if (path == 'playlists') {
      playlistPosts.add(data);
      return {'id': 42};
    }
    if (path == 'dj') {
      djRequests.add(data);
      return {
        'tracks': [0, 1, 2, 3, 4, 5],
        'mode': 'audio',
        'discovery': data['discovery'],
        'reasons': {'0': ['Outside your recent listening rotation.']},
      };
    }
    return {'play': 1, 'revision': 'abcd', 'id': 2};
  }
}

class _DjSmartOutput extends TestGaplessOutput implements SmartOutput {
  int smartCalls = 0;
  @override
  bool get supportsSmartTransitions => true;
  @override
  Future<bool> prepareSmart(AudioSource current, AudioSource? next, Duration overlap) {
    if (next != null && overlap > Duration.zero) smartCalls++;
    return prepareNext(current, next);
  }
}

class _AppFixture {
  _AppFixture({bool gapless = false, bool smart = false})
      : output = smart ? _DjSmartOutput() : gapless ? TestGaplessOutput() : TestOutput();
  final TestOutput output;
  final api = _Client();
  late final player = YamPlayer(output);
  late final library = Library(_LocalStore(), player)..loading = false;
  void connect({bool artwork = false, Map<String, Uint8List> covers = const {}}) {
    final files = _Files(api.person.key, demoArtwork: artwork, customArtwork: covers);
    library
      ..api = api
      ..files = files
      ..catalogue = artwork || covers.isNotEmpty
          ? Catalogue(
              api.collection.songs.values.map(
                (song) =>
                    Song.fromJson({...song.toJson(), 'art': covers.isEmpty ? '${'a' * 64}.png' : '${song.id.toString().padLeft(64, '0')}.png'}),
              ),
            )
          : api.collection
      ..profile = api.person
      ..daily = [
        for (final entry in (api.mixes['daily'] as List)) Mix.fromJson(entry),
      ]
      ..server = 'https://yam.example';
    player.attach(api, files, api.person, library.catalogue);
  }

  void dispose() {
    library.dispose();
    player.dispose();
    output.dispose();
  }
}

final outputFolder = Platform.environment['YAM_SCREENSHOTS'];
Future<void> _fonts(WidgetTester tester) async {
  await tester.runAsync(() async {
    final folder =
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    for (final (name, path) in [
      ('Roboto', '$folder/Roboto-Regular.ttf'),
      ('Roboto', '$folder/Roboto-Bold.ttf'),
      (
        'serif',
        outputFolder != null
            ? '/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf'
            : '$folder/Roboto-Regular.ttf',
      ),
      ('MaterialIcons', '$folder/MaterialIcons-Regular.otf'),
      // Linux widget tests don't have Apple's native system typeface. Use
      // the bundled test font for legible geometry checks only; actual
      // iOS simulator/production builds still use their native typography.
      if (debugDefaultTargetPlatformOverride == TargetPlatform.iOS) ...[
        ('.AppleSystemUIFont', '$folder/Roboto-Regular.ttf'),
        ('CupertinoSystemText', '$folder/Roboto-Regular.ttf'),
        ('CupertinoSystemDisplay', '$folder/Roboto-Regular.ttf'),
      ],
    ]) {
      await ui.loadFontFromList(
        await File(path).readAsBytes(),
        fontFamily: name,
      );
    }
  });
}

Future<void> _awaitArtwork(WidgetTester tester) async {
  final covers = find.descendant(of: find.byType(Cover), matching: find.byType(Image));
  final elements = covers.evaluate().toList();
  expect(elements, isNotEmpty);
  await tester.runAsync(() async {
    await Future.wait(elements.map((element) => precacheImage((element.widget as Image).image, element))).timeout(const Duration(seconds: 8));
  });
  await tester.pumpAndSettle();
  expect(tester.widgetList<RawImage>(find.descendant(of: find.byType(Cover), matching: find.byType(RawImage))).any((raw) => raw.image != null), isTrue);
}

Future<void> _awaitSoftBackdrop(WidgetTester tester) async {
  final ready = find.descendant(of: find.byType(SoftArtworkBackdrop), matching: find.byType(Image));
  for (int attempt = 0; attempt < 20 && ready.evaluate().isEmpty; attempt++) {
    await tester.runAsync(() async { await Future<void>.delayed(const Duration(milliseconds: 50)); });
    await tester.pumpAndSettle();
  }
  expect(ready, findsWidgets);
  await tester.runAsync(() async {
    await Future.wait(ready.evaluate().map((element) =>
        precacheImage((element.widget as Image).image, element))).timeout(const Duration(seconds: 8));
  });
  await tester.pumpAndSettle();
  expect(tester.widgetList<RawImage>(find.descendant(of: find.byType(SoftArtworkBackdrop),
      matching: find.byType(RawImage))).any((raw) => raw.image != null), isTrue);
}

Future<void> _shot(WidgetTester tester, String name) async {
  if (outputFolder == null) return;
  await tester.runAsync(() async {
    final frame = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const Key('capture')),
    );
    final image = await frame.toImage(pixelRatio: 1.75);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$outputFolder/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<_AppFixture> _start(
  WidgetTester tester,
  Size size, {
  bool connected = true,
  bool artwork = false,
  bool gapless = false,
  bool smart = false,
  bool simulatorArtwork = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final fixture = _AppFixture(gapless: gapless, smart: smart);
  if (connected) {
    final covers = simulatorArtwork ? (await tester.runAsync(() async => {
      for (int i = 0; i < 6; i++) '${i.toString().padLeft(64, '0')}.png': await demoCover(i),
    }))! : <String, Uint8List>{};
    fixture.connect(artwork: artwork, covers: covers);
  }
  addTearDown(fixture.dispose);
  await _fonts(tester);
  await tester.pumpWidget(
    RepaintBoundary(key: const Key('capture'), child: YamApp(fixture.library)),
  );
  await tester.pumpAndSettle();
  return fixture;
}

Future<void> _selectTestTab(WidgetTester tester, int index) async {
  final menu = find.byKey(const ValueKey('ios-menu'));
  if (menu.evaluate().isNotEmpty) {
    await tester.tap(menu);
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byKey(ValueKey('nav-$index')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Crossfade artwork holds both covers then slides to the successor', (tester) async {
    final fixture = _AppFixture();
    fixture.connect(artwork: true);
    addTearDown(fixture.dispose);
    final songs = fixture.library.catalogue.songs.values.take(2).toList();
    final pair = ValueNotifier<(Song, Song?)>((songs[0], null));
    addTearDown(pair.dispose);
    await tester.pumpWidget(YamApp(fixture.library, previewHome: Scaffold(
      body: Center(child: ValueListenableBuilder<(Song, Song?)>(valueListenable: pair,
        builder: (_, value, _) => CrossfadeArtwork(value.$1, incoming: value.$2, size: 300))),
    )));
    await tester.pumpAndSettle();
    final outgoing = find.byKey(const ValueKey('crossfade-outgoing-cover'));
    final incoming = find.byKey(const ValueKey('crossfade-incoming-cover'));
    expect(outgoing, findsNothing);
    pair.value = (songs[0], songs[1]);
    await tester.pumpAndSettle();
    final left = tester.getRect(outgoing), right = tester.getRect(incoming);
    expect(left.right, lessThan(right.left));
    expect(left.width, closeTo(141, 1));
    expect(right.width, closeTo(141, 1));
    await tester.pump(const Duration(seconds: 10));
    expect(outgoing, findsOneWidget);
    expect(incoming, findsOneWidget);
    pair.value = (songs[1], null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(tester.getRect(incoming).width, greaterThan(right.width));
    await tester.pumpAndSettle();
    expect(outgoing, findsNothing);
    expect(incoming, findsNothing);
    expect(tester.widget<Cover>(find.byType(Cover)).song.id, songs[1].id);
    // Cancelling during an overlap retracts the incoming cover rather than
    // promoting it, and does not change the current track.
    pair.value = (songs[1], songs[0]);
    await tester.pumpAndSettle();
    expect(incoming, findsOneWidget);
    pair.value = (songs[1], null);
    await tester.pumpAndSettle();
    expect(incoming, findsNothing);
    expect(tester.widget<Cover>(find.byType(Cover)).song.id, songs[1].id);
  });

  testWidgets('Now Playing title and artist navigate without interrupting playback', (tester) async {
    final f = await _start(tester, const Size(390, 844));
    await tester.tap(find.text('Play mix'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('First Light').last);
    await tester.pumpAndSettle();
    final song = f.player.current!;
    await tester.tap(find.byKey(const ValueKey('now-playing-album-link')));
    await tester.pumpAndSettle();
    expect(find.text(song.albumTitle), findsWidgets);
    expect(f.player.current, song);
    expect(f.player.playing, isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('now-playing-artist-link')));
    await tester.pumpAndSettle();
    expect(find.text(song.browseArtists.first), findsWidgets);
    expect(f.player.current, song);
    expect(f.player.playing, isTrue);
    unawaited(f.player.stop());
    await tester.pumpAndSettle();
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('Native lyrics follow seeks and song changes on $platform', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final f = await _start(tester, const Size(390, 844));
      await tester.tap(find.text('Play mix'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('First Light').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Lyrics'));
      await tester.pumpAndSettle();
      expect(find.text('Diagnostic alpha'), findsOneWidget);
      expect(f.player.playing, isTrue);
      await f.player.seek(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('lyrics-1')), findsOneWidget);
      expect(find.text('Diagnostic beta'), findsOneWidget);
      await f.player.seek(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('lyrics-0')), findsOneWidget);
      await f.player.skipToNext();
      await tester.pumpAndSettle();
      expect(find.text('Untimed diagnostic text'), findsOneWidget);
      expect(find.text('Unsynchronized lyrics'), findsOneWidget);
      expect(find.text('Diagnostic beta'), findsNothing);
      expect(f.player.playing, isTrue);
      await f.player.stop();
      await tester.pumpAndSettle();
    });
  }

  testWidgets('Artist avatars use initials in the artist list and detail', (tester) async {
    expect(artistInitials('J. Cole'), 'JC');
    expect(artistInitials('AC/DC'), 'AD');
    expect(artistInitials('Nas'), 'N');
    expect(artistInitials('Édith Piaf'), 'ÉP');
    expect(artistInitials(''), '?');
    final f = await _start(tester, const Size(390, 844), artwork: true);
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Artists'));
    await tester.pumpAndSettle();
    expect(find.byType(ArtistAvatar), findsWidgets);
    final first = tester.widget<ArtistAvatar>(find.byType(ArtistAvatar).first);
    expect(find.descendant(of: find.byType(ArtistAvatar), matching: find.byType(Cover)), findsNothing);
    await tester.tap(find.text(first.name).first);
    await tester.pumpAndSettle();
    final detail = tester.widget<ArtistAvatar>(find.byType(ArtistAvatar).first);
    expect(detail.name, first.name);
    expect(detail.size, 140);
    expect(find.text('Your top songs'), findsOneWidget);
    expect(find.textContaining('start your personal ranking'), findsOneWidget);
    expect(f.player.playing, isFalse);
  });

  testWidgets('Artist portraits use local cache bytes and unmatched names use initials', (tester) async {
    final fixture = _AppFixture();
    fixture.connect(artwork: true);
    addTearDown(fixture.dispose);
    final source = tone(0).toJson();
    final photo = '${'a' * 64}.png';
    final song = Song.fromJson({...source, 'artist_portraits': {'June Ellis': photo}});
    fixture.library.catalogue = Catalogue([song, tone(1)]);
    expect(song.toJson()['artist_portraits'], {'June Ellis': photo});
    expect(fixture.library.catalogue.artistPortraits, {'June Ellis': photo});
    await tester.pumpWidget(YamApp(fixture.library, previewHome: const Scaffold(
      body: Column(children: [
        ArtistAvatar('June Ellis', size: 96),
        ArtistAvatar('Marin', size: 96),
      ]),
    )));
    await tester.pumpAndSettle();
    final avatars = find.byType(ArtistAvatar);
    final photoImage = find.descendant(of: avatars.first, matching: find.byType(Image));
    expect(photoImage, findsOneWidget);
    final element = photoImage.evaluate().single;
    await tester.runAsync(() async {
      await precacheImage((element.widget as Image).image, element).timeout(const Duration(seconds: 8));
    });
    await tester.pumpAndSettle();
    expect(tester.widgetList<RawImage>(find.descendant(of: avatars.first, matching: find.byType(RawImage))).any((raw) => raw.image != null), isTrue);
    expect(find.descendant(of: avatars.last, matching: find.text('M')), findsOneWidget);
    expect(find.descendant(of: avatars.last, matching: find.byType(Image)), findsNothing);
  });

  testWidgets('Artist detail shows local portrait attribution without opening external links', (tester) async {
    final f = await _start(tester, const Size(390, 844), artwork: true);
    final song = Song.fromJson({...tone(0).toJson(),
      'artist_portraits': {'June Ellis': '${'a' * 64}.png'},
      'artist_portrait_credits': {'June Ellis': {
        'creator': 'Fixture photographer', 'source': 'https://example.org/photo',
        'license_url': 'https://creativecommons.org/licenses/by/4.0/',
        'changes': 'Resized',
      }},
    });
    f.library.catalogue = Catalogue([song]);
    expect(song.toJson()['artist_portrait_credits'], song.artistPortraitCredits);
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Artists'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('June Ellis'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Photo credit'));
    await tester.pumpAndSettle();
    final text = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(text.data, contains('Fixture photographer'));
    expect(text.data, contains('https://example.org/photo'));
    expect(text.data, contains('https://creativecommons.org/licenses/by/4.0/'));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });

  testWidgets('Other-device presence is visible without starting local playback', (tester) async {
    final fixture = await _start(tester, const Size(360, 740));
    fixture.library.remotePresence = 'Playing on another device · Browser · Diagnostic tone';
    // Rebuild using the same library to avoid replacing the playback handler.
    await tester.pumpWidget(YamApp(fixture.library));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('remote-presence')), findsOneWidget);
    expect(find.textContaining('Diagnostic tone'), findsOneWidget);
    expect(fixture.player.playing, isFalse);
  });

  testWidgets('Android playback transition switch works offline and saves on device', (tester) async {
    final f = await _start(tester, const Size(360, 740), gapless: true);
    f.library.offline = true;
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    final gapless = find.widgetWithText(SwitchListTile, 'Gapless playback');
    expect(gapless, findsOneWidget);
    expect(tester.widget<SwitchListTile>(gapless).value, isFalse);
    await tester.tap(gapless);
    await tester.pumpAndSettle();
    expect(f.player.gapless, isTrue);
    expect((f.library.device as _LocalStore).rememberedGapless, isTrue);
    expect(tester.widget<SwitchListTile>(gapless).value, isTrue);
  });

  testWidgets(
    'Transparent selections save immediately and survive reopening settings',
    (tester) async {
      final f = await _start(tester, const Size(360, 740));
      Future<void> tap(Finder item) async {
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('Settings'));
      await tap(find.text('Transparent'));
      await tap(find.text('Dark'));
      expect(f.library.previewTheme, isNull);
      expect(f.library.user.theme, 'glass-dark');
      expect(
        Theme.of(tester.element(find.text('Dark'))).brightness,
        Brightness.dark,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(find.byTooltip('Settings'));
      expect(f.library.appearance, 'glass-dark');
      await tap(find.text('Light'));
      expect(f.library.user.theme, 'glass-light');
      expect(f.library.previewTheme, isNull);
      await tap(find.text('Reset to Transparent'));
      expect(f.library.user.theme, 'glass');
    },
  );

  testWidgets('Android fast scrolling retains selected palette and no live blur', (tester) async {
    final f = await _start(tester, const Size(390, 844), artwork: true);
    for (final theme in ['glass-light', 'glass-dark']) {
      await f.library.setTheme(theme);
      await tester.pumpAndSettle();
      final expected = tester.widget<MaterialApp>(find.byType(MaterialApp)).theme;
      final home = find.byKey(const PageStorageKey('home'));
      final surface = Theme.of(tester.element(home)).colorScheme.surface;
      for (var pass = 0; pass < 4; pass++) {
        await tester.fling(home, Offset(0, pass.isEven ? -300 : 300), 3000);
        for (var frame = 0; frame < 16; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).theme, same(expected));
          expect(Theme.of(tester.element(home)).colorScheme.surface, surface);
          expect(find.byType(BackdropFilter), findsNothing);
          expect(find.byType(ImageFiltered), findsNothing);
          expect(find.byType(SoftArtworkBackdrop), findsWidgets);
        }
      }
      expect(f.library.appearance, theme);
    }
  });

  testWidgets('Mobile glass displays artwork and accessible transport', (
    tester,
  ) async {
    final f = await _start(tester, const Size(390, 844), artwork: true);
    await f.library.setTheme('glass-dark');
    await tester.pumpAndSettle();
    expect(find.textContaining('MADE FOR YOU'), findsNothing);
    expect(
      find.ancestor(of: find.text('Play mix'), matching: find.byType(GlassPanel)),
      findsOneWidget,
    );
    await tester.tap(find.text('Play mix'));
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(SoftArtworkBackdrop), findsWidgets);
    expect(
      find.descendant(of: find.byType(Cover), matching: find.byType(Image)),
      findsWidgets,
    );
    await _awaitArtwork(tester);
    final dock = tester.getRect(find.byKey(const ValueKey('docked-navigation')));
    final mini = tester.getRect(find.byKey(const ValueKey('floating-mini-player')));
    expect(dock.left, 0);
    expect(dock.right, 390);
    expect(dock.bottom, 844);
    expect(mini.bottom, lessThanOrEqualTo(dock.top));
    await _shot(tester, 'glass-home');
    await tester.tap(find.text('First Light').last);
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(SoftArtworkBackdrop), findsWidgets);
    expect(find.text('NOW PLAYING'), findsOneWidget);
    final transport = tester.getRect(find.byKey(const ValueKey('now-playing-transport')));
    expect(transport.bottom, inInclusiveRange(810.0, 844.0));
    final cover = tester.getRect(find.byKey(const ValueKey('now-playing-artwork')));
    expect(transport.top - cover.bottom, inInclusiveRange(20.0, 85.0));
    // The full transport must not be boxed in; only Play/Pause is glass.
    final transportFinder = find.byKey(const ValueKey('now-playing-transport'));
    expect(find.ancestor(of: transportFinder, matching: find.byType(GlassPanel)), findsNothing);
    expect(find.descendant(of: transportFinder, matching: find.byType(GlassPanel)), findsOneWidget);
    expect(find.descendant(of: transportFinder, matching: find.byType(Divider)), findsNothing);
    expect(cover.width, greaterThan(300));
    await _awaitArtwork(tester);
    await _shot(tester, 'glass-playing');
    await tester.tap(find.byTooltip('Play queue'));
    await tester.pumpAndSettle();
    await _shot(tester, 'glass-queue');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Minimize'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await _shot(tester, 'glass-settings');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mixes'));
    await tester.pumpAndSettle();
    await _shot(tester, 'glass-mixes');
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'First');
    await tester.pumpAndSettle();
    await _shot(tester, 'glass-search');
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    await _shot(tester, 'glass-library');
    unawaited(f.player.stop());
    await tester.pumpAndSettle();
  });

  testWidgets('iPhone browser header keeps search, menu, create and profile accessible', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final f = await _start(tester, const Size(402, 874), artwork: true);
    await f.library.setTheme('glass-dark');
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('ios-search-field'));
    final menu = find.byKey(const ValueKey('ios-menu'));
    final field = tester.getRect(search), navigation = tester.getRect(menu);
    final create = tester.getRect(find.byTooltip('New playlist'));
    final profile = tester.getRect(find.byTooltip('Settings'));
    expect(field.left, greaterThan(navigation.right - 1));
    expect(field.right, lessThanOrEqualTo(create.left));
    expect(create.right, lessThanOrEqualTo(profile.left));
    expect(field.center.dy, closeTo(navigation.center.dy, 2));
    expect(field.height, greaterThanOrEqualTo(40));
    expect(find.byKey(const ValueKey('docked-navigation')), findsNothing);
    for (final (index, label) in [(0, 'Home'), (1, 'Mixes'), (3, 'Library')]) {
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('nav-$index')), findsOneWidget);
      expect(find.text(label), findsWidgets);
      await tester.tap(find.byKey(ValueKey('nav-$index')));
      await tester.pumpAndSettle();
      expect(search, findsOneWidget);
    }
    await tester.tap(search);
    await tester.enterText(search, 'First');
    await tester.pumpAndSettle();
    expect(find.text('First Light'), findsOneWidget);
    await _shot(tester, 'ios-layout-search');
    await _selectTestTab(tester, 3);
    expect(find.text('Liked songs'), findsOneWidget);
    await tester.tap(find.byTooltip('New playlist'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('iPhone browser floating full transport preserves safe areas, state and scroll', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.padding = const FakeViewPadding(top: 62, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 62, bottom: 34);
    final f = await _start(tester, const Size(402, 874), simulatorArtwork: true);
    await f.library.setTheme('glass-dark');
    await tester.pumpAndSettle();
    final home = find.byKey(const PageStorageKey('home'));
    final title = tester.getRect(find.text('Daily mix 01'));
    final sleeve = find.byKey(const ValueKey('ios-browser-sleeve'));
    expect(tester.getRect(sleeve).left, greaterThan(title.left));
    expect(tester.getRect(sleeve).height, greaterThan(tester.getRect(sleeve).width));
    expect(tester.getRect(find.byKey(const ValueKey('ios-menu'))).top, greaterThanOrEqualTo(62));
    final album = find.byKey(const ValueKey('home-album-0'));
    expect(tester.getRect(album).width, 148);
    await tester.tap(find.text('Play mix'));
    await tester.pumpAndSettle();
    final mini = find.byKey(const ValueKey('floating-mini-player'));
    final rect = tester.getRect(mini);
    expect(rect.left, 8);
    expect(rect.right, 394);
    expect(rect.bottom, lessThanOrEqualTo(840));
    expect(rect.height, greaterThan(130));
    expect(find.byKey(const ValueKey('docked-navigation')), findsNothing);
    expect(find.descendant(of: mini, matching: find.byType(BackdropFilter)), findsOneWidget);
    for (final tooltip in ['Shuffle', 'Previous', 'Pause', 'Next', 'Repeat off', 'Equalizer', 'Play queue']) {
      expect(find.descendant(of: mini, matching: find.byTooltip(tooltip)), findsOneWidget);
    }
    await _awaitArtwork(tester);
    await _awaitSoftBackdrop(tester);
    await _shot(tester, 'ios-home-matched');

    await tester.tap(find.descendant(of: mini, matching: find.byTooltip('Pause')));
    await tester.pumpAndSettle();
    expect(f.player.playing, isFalse);
    await tester.tap(find.descendant(of: mini, matching: find.byTooltip('Play')));
    await tester.pumpAndSettle();
    expect(f.player.playing, isTrue);
    final seek = find.byKey(const ValueKey('ios-transport-seek'));
    await tester.tap(seek);
    await tester.pumpAndSettle();
    expect(f.player.position.inSeconds, greaterThan(0));
    final likedBefore = f.library.user.likes.contains(f.player.current!.id);
    await tester.tap(find.byTooltip(likedBefore ? 'Unlike' : 'Like song'));
    await tester.pumpAndSettle();
    expect(f.library.user.likes.contains(f.player.current!.id), !likedBefore);
    await tester.tap(find.byTooltip('Shuffle'));
    await tester.pumpAndSettle();
    expect(f.player.order.shuffled, isTrue);
    await tester.tap(find.byTooltip('Repeat off'));
    await tester.pumpAndSettle();
    expect(f.player.order.repeat.name, isNot('off'));
    final current = f.player.current!.id;
    await tester.tap(find.byKey(const ValueKey('ios-queue-count')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Play queue ·'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Equalizer'));
    await tester.pumpAndSettle();
    expect(find.text('Equalizer'), findsWidgets);
    expect(f.player.current!.id, current);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(f.player.current!.id, current);

    final scroll = tester.stateList<ScrollableState>(find.descendant(of: home, matching: find.byType(Scrollable)))
        .firstWhere((state) => state.axisDirection == AxisDirection.down);
    final before = tester.getRect(mini);
    scroll.position.jumpTo(120);
    await tester.pumpAndSettle();
    expect(tester.getRect(mini), before);
    await _shot(tester, 'ios-home-matched-scroll');
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final last = find.text('Yam Replay');
    expect(last.hitTestable(), findsOneWidget);
    expect(tester.getRect(last).bottom, lessThan(tester.getRect(mini).top));
    await f.library.setTheme('glass-light');
    await tester.pumpAndSettle();
    await _shot(tester, 'ios-home-matched-light-scroll');
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(highContrast: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpAndSettle();
    expect(find.descendant(of: mini, matching: find.byType(BackdropFilter)), findsNothing);
    expect(find.byKey(const ValueKey('ios-transport-seek')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Compare identical library, artwork, profile, viewport and playback state.
  // Only actual OS safe insets vary; these are Flutter widget screenshots,
  // not native simulator captures or depictions of status/home-indicator UI.
  for (final (platform, top, bottom, name) in [
    (TargetPlatform.android, 24.0, 24.0, 'android'),
  ]) {
    testWidgets('$name safe insets preserve shared navigation and album captions', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.padding = FakeViewPadding(top: top, bottom: bottom);
      tester.view.viewPadding = FakeViewPadding(top: top, bottom: bottom);
      final f = await _start(tester, const Size(402, 874), artwork: true);
      await f.library.setTheme('glass-dark');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Play mix'));
      await tester.pumpAndSettle();
      final dock = tester.getRect(find.byKey(const ValueKey('docked-navigation')));
      final mini = tester.getRect(find.byKey(const ValueKey('floating-mini-player')));
      final logo = tester.getRect(find.byKey(ValueKey(platform == TargetPlatform.iOS ? 'ios-header-mark' : 'header-mark')));
      final homeTab = tester.getRect(find.byKey(const ValueKey('nav-0')));
      final album = find.byKey(const ValueKey('home-album-0'));
      final artist = find.descendant(of: album, matching: find.text('June Ellis'));
      expect(logo.top, greaterThanOrEqualTo(top));
      if (platform == TargetPlatform.iOS) {
        expect(dock.left, 18);
        expect(dock.right, 384);
        expect(dock.bottom, 874 - bottom - 6);
        expect(mini.left, 0);
        expect(mini.right, 402);
        final glass = tester.widgetList<GlassPanel>(find.descendant(
            of: find.byKey(const ValueKey('docked-navigation')),
            matching: find.byType(GlassPanel))).single;
        expect(glass.radius, 28);
        expect(glass.control, isTrue);
        final miniGlass = tester.widget<GlassPanel>(find.byKey(const ValueKey('floating-mini-player')));
        expect(miniGlass.anchored, isTrue);
        expect(miniGlass.radius, 0);
        expect(miniGlass.overContent, isTrue);
        expect(glass.overContent, isTrue);
        expect(find.byKey(const ValueKey('ios-home-glass-underlay')), findsOneWidget);
        expect(find.descendant(of: find.byKey(const ValueKey('floating-mini-player')),
            matching: find.byType(BackdropFilter)), findsNothing);
        expect(find.byKey(const ValueKey('nav-2')), findsNothing);
      } else {
        expect(dock.left, 0);
        expect(dock.right, 402);
        expect(dock.bottom, 874);
        expect(find.byKey(const ValueKey('nav-2')), findsOneWidget);
      }
      expect(homeTab.height, greaterThanOrEqualTo(44));
      expect(homeTab.bottom, lessThanOrEqualTo(874 - bottom));
      expect(mini.bottom, lessThanOrEqualTo(dock.top));
      expect(artist, findsOneWidget);
      await _awaitArtwork(tester);
      await _awaitSoftBackdrop(tester);
      await _shot(tester, '$name-insets-home-playing');
      // The exact shared Home shelf may extend below the fold with real safe
      // insets. Scroll the actual measured obstruction plus gesture slop;
      // the larger iPhone chrome needs more travel than the Android dock.
      final obscured = tester.getRect(artist).bottom - mini.top;
      if (obscured > 0) {
        await tester.drag(find.byKey(const PageStorageKey('home')), Offset(0, -(obscured + 42)));
        await tester.pumpAndSettle();
      }
      expect(tester.getRect(artist).bottom, lessThanOrEqualTo(mini.top));
      await tester.tap(find.text('First Light').last);
      await tester.pumpAndSettle();
      await _awaitArtwork(tester);
      await _awaitSoftBackdrop(tester);
      await _shot(tester, '$name-insets-now-playing');
      await tester.tap(find.byTooltip('Minimize'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Back'), findsOneWidget);
      await _awaitSoftBackdrop(tester);
      await _shot(tester, '$name-insets-settings');
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey(platform == TargetPlatform.iOS ? 'ios-header-mark' : 'header-mark')), findsOneWidget);
    });
  }

  for (final (platform, top, bottom, name) in [
    (TargetPlatform.android, 24.0, 24.0, 'android'),
  ]) {
    testWidgets('$name Home matched simulator artwork comparison', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.padding = FakeViewPadding(top: top, bottom: bottom);
      tester.view.viewPadding = FakeViewPadding(top: top, bottom: bottom);
      final f = await _start(tester, const Size(402, 874), simulatorArtwork: true);
      await f.library.setTheme('glass-dark');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Play mix'));
      await tester.pumpAndSettle();
      await _awaitArtwork(tester);
      await _awaitSoftBackdrop(tester);
      await _shot(tester, '$name-home-matched');
      final home = find.byKey(const PageStorageKey('home'));
      // Both platforms now use the same actual Android Home component metrics.
      final title = tester.widget<Text>(find.descendant(of: home, matching: find.text('Daily mix 01')));
      expect(title.style!.fontSize, 38);
      final album = find.byKey(const ValueKey('home-album-0'));
      expect(tester.getRect(album).width, 146);
      final sleeve = find.descendant(of: home, matching: find.byType(Sleeve)).first;
      expect(tester.getRect(sleeve).width, closeTo((402 - 2 * gutter) * .36, .1));
      final scroll = tester.stateList<ScrollableState>(find.descendant(of: home, matching: find.byType(Scrollable)))
          .firstWhere((state) => state.axisDirection == AxisDirection.down);
      final miniFinder = find.byKey(const ValueKey('floating-mini-player'));
      final dockFinder = find.byKey(const ValueKey('docked-navigation'));
      Future<List<Color>> sampleChrome() async {
        final mini = tester.getRect(miniFinder), dock = tester.getRect(dockFinder);
        return (await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('capture')));
          final image = await boundary.toImage(pixelRatio: 1);
          try {
            final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
            Color pixel(double x, double y) {
              final offset = (y.round() * image.width + x.round()) * 4;
              return Color.fromARGB(data.getUint8(offset + 3), data.getUint8(offset),
                  data.getUint8(offset + 1), data.getUint8(offset + 2));
            }
            // Fixed blank pixels within each real glass surface, not the
            // bright icons/labels, unaffected by playback or scrolling text.
            return [pixel(mini.left + mini.width * .60, mini.top + 13),
              pixel(dock.left + 28, dock.center.dy)];
          } finally { image.dispose(); }
        }))!;
      }
      double difference(Color a, Color b) => (a.r-b.r).abs() + (a.g-b.g).abs() + (a.b-b.b).abs();
      double contrast(Color a, Color b) {
        final x = a.computeLuminance(), y = b.computeLuminance();
        return (x > y ? x + .05 : y + .05) / (x > y ? y + .05 : x + .05);
      }
      final initial = platform == TargetPlatform.iOS ? await sampleChrome() : <Color>[];
      scroll.position.jumpTo(120);
      await tester.pumpAndSettle();
      await _shot(tester, '$name-home-matched-scroll');
      if (platform == TargetPlatform.iOS) {
        expect(find.byKey(const ValueKey('ios-home-glass-underlay')), findsOneWidget);
        final moving = await sampleChrome();
        // Same song/background, same controls, only actual library CONTENT
        // moved beneath them. Both rendered background pixels must change.
        expect(f.player.current?.id, 0);
        expect(difference(initial[0], moving[0]), greaterThan(.025));
        expect(difference(initial[1], moving[1]), greaterThan(.025));
        final mini = tester.getRect(miniFinder);
        final safePadding = tester.widget<ListView>(home).padding!.resolve(TextDirection.ltr).bottom;
        expect(safePadding, greaterThanOrEqualTo(874 - mini.top));
        scroll.position.jumpTo(scroll.position.maxScrollExtent);
        await tester.pumpAndSettle();
        final last = find.text('Northern Trail');
        expect(last.hitTestable(), findsOneWidget);
        expect(tester.getRect(last).bottom, lessThan(mini.top));
        // Dark and Light labels must stay legible over moving content, and
        // the accessibility mode must switch back to opaque safe chrome.
        for (final theme in ['glass-dark', 'glass-light']) {
          await f.library.setTheme(theme);
          await tester.pumpAndSettle();
          await _awaitSoftBackdrop(tester);
          for (final offset in [0.0, 120.0]) {
            scroll.position.jumpTo(offset);
            await tester.pumpAndSettle();
            final samples = await sampleChrome();
            final colors = Theme.of(tester.element(miniFinder)).colorScheme;
            expect(contrast(samples[0], colors.onSurface), greaterThanOrEqualTo(4.5));
            expect(contrast(samples[0], colors.onSurfaceVariant), greaterThanOrEqualTo(4.5));
            final light = colors.brightness == Brightness.light;
            expect(contrast(samples[1], light ? Colors.white : colors.primary), greaterThanOrEqualTo(4.5));
            expect(contrast(samples[1], light ? Color.alphaBlend(Colors.white70, samples[1]) : colors.onSurfaceVariant), greaterThanOrEqualTo(4.5));
          }
        }
        await _shot(tester, 'ios-home-matched-light-scroll');
        tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(highContrast: true);
        addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('ios-home-glass-underlay')), findsNothing);
        expect(tester.widget<GlassPanel>(miniFinder).overContent, isFalse);
      }

    });
  }

  testWidgets('iPhone grouped glass settings preserve all controls and appearance choices', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.padding = const FakeViewPadding(top: 62, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 62, bottom: 34);
    final f = await _start(tester, const Size(402, 874), artwork: true, gapless: true);
    await f.library.setTheme('glass-dark');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play mix'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    final groups = find.byType(cupertino.CupertinoListSection);
    expect(groups, findsWidgets);
    expect(find.text('Paper'), findsNothing); // Appearance controls live on their own screen.
    final playback = find.byKey(const ValueKey('ios-settings-group-Playback'));
    expect((tester.widget<cupertino.CupertinoListSection>(playback).decoration!.color!).a, lessThan(.5));
    final switches = find.descendant(of: playback, matching: find.byType(cupertino.CupertinoSwitch));
    expect(switches, findsNWidgets(2));
    final gapless = f.player.gapless;
    final autoplay = f.player.autoplay;
    await tester.tap(switches.first);
    await tester.pumpAndSettle();
    expect(f.player.gapless, !gapless);
    await tester.tap(switches.last);
    await tester.pumpAndSettle();
    expect(f.player.autoplay, !autoplay);
    await tester.tap(switches.first);
    await tester.pumpAndSettle();
    await tester.tap(switches.last);
    await tester.pumpAndSettle();
    expect(f.player.gapless, gapless);
    expect(f.player.autoplay, autoplay);
    await tester.ensureVisible(find.text('Appearance'));
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    expect(find.text('Theme'), findsOneWidget);
    expect(find.text('Transparent mode'), findsOneWidget);
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(f.library.appearance, 'glass-light');
    await tester.ensureVisible(find.text('Paper'));
    await tester.tap(find.text('Paper'));
    await tester.pumpAndSettle();
    expect(f.library.appearance, 'paper');
    expect(find.text('Transparent mode'), findsNothing);
    await tester.tap(find.text('Transparent'));
    await tester.pumpAndSettle();
    expect(f.library.appearance, 'glass');
    await tester.ensureVisible(find.text('Dark'));
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(f.library.appearance, 'glass-dark');
    await _awaitSoftBackdrop(tester);
    await _shot(tester, 'ios-glass-appearance');
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Transparent · Dark'), findsOneWidget);
    final settings = find.byKey(const ValueKey('ios-settings-list'));
    for (final label in ['Equalizer', 'Music taste', 'Send to another device', 'Resume here',
      'Scan library', 'Downloads', 'Sign out or change server', 'Open-source licenses']) {
      await tester.scrollUntilVisible(find.text(label), 85,
        scrollable: find.descendant(of: settings, matching: find.byType(Scrollable)));
      await tester.pumpAndSettle();
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    await _shot(tester, 'ios-glass-settings-bottom');
    await tester.tap(find.text('Sign out or change server'));
    await tester.pumpAndSettle();
    expect(find.text('Sign out?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(f.library.connected, isTrue);
  });

  testWidgets('iPhone anchored transport shows artwork through glass in dark and light', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.padding = const FakeViewPadding(top: 62, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 62, bottom: 34);
    final f = await _start(tester, const Size(402, 874), artwork: true);
    await f.library.setTheme('glass-dark');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play mix'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    final mini = find.byKey(const ValueKey('floating-mini-player'));
    double contrast(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return (x > y ? x + .05 : y + .05) / (x > y ? y + .05 : x + .05);
    }
    for (final theme in ['glass-dark', 'glass-light']) {
      await f.library.setTheme(theme);
      await tester.pumpAndSettle();
      await _awaitSoftBackdrop(tester);
      final strip = tester.widget<GlassPanel>(mini);
      final rect = tester.getRect(mini);
      final colors = Theme.of(tester.element(mini)).colorScheme;
      expect(strip.anchored, isTrue);
      expect(rect.left, 0);
      expect(rect.right, 402);
      expect(rect.bottom, lessThanOrEqualTo(840));
      expect(find.descendant(of: mini, matching: find.byType(BackdropFilter)), findsOneWidget);
      expect(tester.widgetList<ColoredBox>(find.descendant(of: mini, matching: find.byType(ColoredBox)))
          .any((w) => w.color.a <= .23), isTrue);
      // Render actual pixels in the blank center of the strip, away from
      // artwork thumbnail, metadata, transport icons and the progress line.
      final button = tester.getRect(find.byTooltip('Pause'));
      final eq = tester.getRect(find.text('Equalizer'));
      final samples = await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('capture')));
        final image = await boundary.toImage(pixelRatio: 1);
        try {
          final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          Color pixel(double x, double y) {
            final offset = (y.round() * image.width + x.round()) * 4;
            return Color.fromARGB(data.getUint8(offset + 3), data.getUint8(offset),
                data.getUint8(offset + 1), data.getUint8(offset + 2));
          }
          return [
            pixel(rect.left + rect.width * .61, rect.center.dy),
            pixel(button.center.dx + button.width * .31, button.center.dy),
            pixel(eq.right - 28, eq.center.dy),
          ];
        } finally { image.dispose(); }
      });
      expect(samples, isNotNull);
      final sample = samples![0];
      expect(sample, isNot(colors.surface));
      final channels = [sample.r, sample.g, sample.b]..sort();
      expect(channels.last - channels.first, greaterThan(.025));
      expect(contrast(sample, colors.onSurface), greaterThanOrEqualTo(4.5));
      expect(contrast(sample, colors.onSurfaceVariant), greaterThanOrEqualTo(4.5));
      expect(contrast(samples[1], colors.brightness == Brightness.light ? Colors.white : colors.onSurface), greaterThanOrEqualTo(3));
      expect(contrast(samples[2], colors.onSurface), greaterThanOrEqualTo(4.5));
      expect(contrast(samples[2], colors.onSurfaceVariant), greaterThanOrEqualTo(4.5));
      await _shot(tester, 'ios-glass-settings-${theme.endsWith('dark') ? 'dark' : 'light'}');
    }
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(highContrast: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpAndSettle();
    expect(find.descendant(of: mini, matching: find.byType(BackdropFilter)), findsNothing);
  });

  testWidgets('First launch asks for a server before showing credentials', (
    tester,
  ) async {
    await _start(tester, const Size(360, 740), connected: false);
    await _shot(tester, 'connect');
    expect(find.text('Server address'), findsOneWidget);
    expect(find.ancestor(of: find.text('Continue'), matching: find.byType(GlassPanel)), findsOneWidget);
    expect(find.text('Password'), findsNothing);
    await tester.enterText(find.byType(TextField), 'file:///music');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('server address with an optional port'),
      findsOneWidget,
    );
  });

  testWidgets('Browse mixes, playback, queue, likes, search, settings and EQ', (
    tester,
  ) async {
    final f = await _start(tester, const Size(390, 844));
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await _shot(tester, 'home');
    await tap(find.text('Play mix'));
    expect(f.player.current?.title, 'First Light');
    await tap(find.text('First Light').last);
    await _shot(tester, 'playing');
    await tap(find.byTooltip('Like song'));
    expect(f.library.user.likes, contains(0));
    await tap(find.byTooltip('Next'));
    expect(f.player.current?.title, 'Still Water');
    await tap(find.byTooltip('Play queue'));
    await _shot(tester, 'queue');
    await tap(find.byTooltip('Remove from queue').first);
    expect(f.player.order.songs, hasLength(2));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.byTooltip('Minimize'));
    await tap(find.text('Mixes'));
    await _shot(tester, 'mixes');
    await tester.scrollUntilVisible(find.text('Daily mix 02'), 220, scrollable: find.byType(Scrollable).first);
    await tap(find.text('Daily mix 02'));
    await tap(find.byTooltip('Song options').first);
    await _shot(tester, 'options');
    await tap(find.text('Song Radio'));
    expect(find.text('Song Radio'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.text('Search'));
    await tester.enterText(find.byType(TextField), 'City June');
    await tester.pumpAndSettle();
    expect(find.text('No results'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Ellis Light');
    await tester.pumpAndSettle();
    expect(find.text('First Light'), findsOneWidget);
    await tap(find.text('Library'));
    await _shot(tester, 'library');
    await tap(find.text('Liked songs'));
    expect(find.text('First Light'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(find.byTooltip('Settings'));
    await tap(find.text('Lagoon'));
    await _shot(tester, 'settings');
    await tap(find.text('Equalizer'));
    await tap(find.text('Bass'));
    await _shot(tester, 'eq');
    await tap(find.text('Save'));
    expect(f.library.user.eq.bands.first, 6);
    unawaited(f.player.stop());
    await tester.pumpAndSettle();
    expect(f.player.playing, isFalse);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('Yam DJ is available only in Mixes on $platform', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final f = await _start(tester, const Size(390, 844));
      final home = find.byKey(const PageStorageKey('home'));
      final dj = find.text('Yam DJ');
      expect(home, findsOneWidget);
      expect(find.text('Play mix'), findsOneWidget);
      // The former Home card lived below the recently played tracks. Visit
      // the bottom as well, so an offscreen, lazy ListView child can't pass.
      for (var i = 0; i < 3; i++) {
        await tester.drag(home, const Offset(0, -1800));
        await tester.pumpAndSettle();
      }
      expect(dj, findsNothing);
      expect(f.api.djRequests, isEmpty);
      await _selectTestTab(tester, 1);
      await tester.pumpAndSettle();
      expect(find.byKey(const PageStorageKey('mixes')), findsOneWidget);
      expect(dj, findsOneWidget);
      expect(f.api.djRequests, isNotEmpty);
      expect(find.text('Standard playback · Smart mixing is not yet available on this device.'), findsOneWidget);
      expect(find.byKey(const ValueKey('dj-smart-mixing')), findsNothing);
      await tester.ensureVisible(find.text('Play DJ'));
      await tester.tap(find.text('Play DJ'));
      await tester.pumpAndSettle();
      expect(f.player.djMood, isNotNull);
      final queue = f.player.order.songs.map((s) => s.id).toList();
      final calls = f.api.djRequests.length;
      await _selectTestTab(tester, 0);
      await tester.pumpAndSettle();
      expect(dj, findsNothing);
      expect(f.player.djMood, isNotNull);
      expect(f.player.order.songs.map((s) => s.id).toList(), queue);
      await _selectTestTab(tester, 1);
      await tester.pumpAndSettle();
      expect(find.text('In this session'), findsOneWidget);
      expect(f.player.order.songs.map((s) => s.id).toList(), queue);
      expect(f.api.djRequests.length, calls);
      await f.player.stop();
      await tester.pumpAndSettle();
    });
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('Timed mixes preview and atomically save on $platform', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final f = await _start(tester, const Size(390, 844));
      expect(find.text('Timed mix'), findsNothing);
      final before = f.player.order.songs.map((s) => s.id).toList();
      await _selectTestTab(tester, 1);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Timed mix'));
      await tester.pumpAndSettle();
      expect(f.api.timedRequests, isEmpty);
      final minutes = find.byKey(const ValueKey('timed-mix-minutes'));
      await tester.enterText(minutes, '0');
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('timed-mix-error')), findsOneWidget);
      expect(f.api.timedRequests, isEmpty);
      await tester.enterText(minutes, '8');
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      expect(f.api.timedRequests, [{'minutes': 8, 'mood': 'auto'}]);
      expect(f.api.playlistPosts, isEmpty);
      expect(find.text('2 songs · 5:28 of 8 min before fades'), findsOneWidget);
      expect(find.byKey(const ValueKey('timed-mix-track-0')), findsOneWidget);
      expect(f.player.order.songs.map((s) => s.id).toList(), before);
      await tester.ensureVisible(find.byKey(const ValueKey('timed-mix-name')));
      await tester.enterText(find.byKey(const ValueKey('timed-mix-name')), 'My eight minutes');
      await tester.ensureVisible(find.text('Save playlist'));
      await tester.tap(find.text('Save playlist'));
      await tester.pumpAndSettle();
      expect(f.api.playlistPosts, [{'name': 'My eight minutes', 'tracks': [2, 1]}]);
      final saved = f.library.user.lists.singleWhere((list) => list.id == 42);
      expect(saved.tracks, [2, 1]);
      expect(find.text('My eight minutes'), findsOneWidget);
      expect(f.player.order.songs.map((s) => s.id).toList(), before);
    });
  }

  testWidgets('Timed mix rejects duplicate, stale and cross-profile plans', (tester) async {
    final f = await _start(tester, const Size(390, 844));
    f.api.timedResult = {'tracks': [1, 1], 'duration': 328.8};
    await expectLater(f.library.previewTimedMix(8, 'auto'), throwsA(isA<Failure>()));
    f.api.timedResult = {'tracks': [1, 99], 'duration': 328.8};
    await expectLater(f.library.previewTimedMix(8, 'auto'), throwsA(isA<Failure>()));
    f.api.timedResult = {'tracks': [1, 2], 'duration': 328.8};
    final plan = await f.library.previewTimedMix(8, 'auto');
    f.library.catalogue = Catalogue([tone(1)]);
    await expectLater(f.library.saveTimedMix(plan, 'Do not save'), throwsA(isA<Failure>()));
    f.library.catalogue = f.api.collection;
    f.library.profile = Profile.fromJson({'profileKey': '9' * 32, 'name': 'Other', 'admin': 0});
    await expectLater(f.library.saveTimedMix(plan, 'Do not save'), throwsA(isA<Failure>()));
    expect(f.api.playlistPosts, isEmpty);
  });

  testWidgets('DJ Smart mixing is explicit and stays inside its session', (tester) async {
    final f = await _start(tester, const Size(390, 844), smart: true);
    final player = f.player, output = f.output as _DjSmartOutput;
    const custom = TransitionPolicy(TransitionPreset.custom, Duration(seconds: 9));
    player.applyPolicy('playlist:1', custom);
    await tester.tap(find.text('Mixes'));
    await tester.pumpAndSettle();
    final mixing = find.byKey(const ValueKey('dj-smart-mixing'));
    expect(mixing, findsOneWidget);
    expect(tester.widget<SwitchListTile>(mixing).value, isTrue);
    await tester.ensureVisible(find.text('Play DJ'));
    await tester.tap(find.text('Play DJ'));
    await tester.pumpAndSettle();
    expect(player.djMood, isNotNull);
    expect(player.policy.preset, TransitionPreset.auto);
    expect(output.smartCalls, greaterThan(0));
    await tester.drag(find.byKey(const PageStorageKey('mixes')), const Offset(0, 330));
    await tester.pumpAndSettle();
    await tester.ensureVisible(mixing);
    await tester.pumpAndSettle();
    await tester.tap(mixing);
    await tester.pumpAndSettle();
    expect(player.policy.preset, TransitionPreset.off);
    await tester.tap(mixing);
    await tester.pumpAndSettle();
    expect(player.policy.preset, TransitionPreset.auto);
    await player.start([f.library.catalogue.songs[1]!, f.library.catalogue.songs[2]!], 0, 'playlist:1');
    await tester.pumpAndSettle();
    expect(player.djMood, isNull);
    expect(player.policy.preset, TransitionPreset.custom);
    expect(player.policy.overlap, const Duration(seconds: 9));
    expect(player.policyFor(null).preset, TransitionPreset.off);
    await player.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('DJ card uses one translucent surface in both Transparent modes', (tester) async {
    final f = await _start(tester, const Size(390, 844), artwork: true);
    await tester.tap(find.text('Mixes'));
    await tester.pumpAndSettle();
    for (final mode in ['glass-light', 'glass-dark']) {
      await f.library.setTheme(mode);
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('dj-surface'));
      expect(panel, findsOneWidget);
      final glass = tester.widget<GlassPanel>(panel);
      expect(glass.control, isFalse);
      expect(glass.blur, isFalse);
      final clip = tester.widget<ClipRRect>(find.descendant(
        of: panel, matching: find.byType(ClipRRect),
      ).first);
      expect(clip.child, isA<ColoredBox>());
      final film = (clip.child! as ColoredBox).color;
      expect(film.a, greaterThan(0));
      expect(film.a, lessThan(.25));
      expect(find.text('Yam DJ'), findsOneWidget);
      expect(find.text('YOUR LIBRARY, IN THE MIX'), findsNothing);
      expect(find.byIcon(Icons.sensors), findsNothing);
      expect(find.text('Play DJ'), findsOneWidget);
      expect(find.text('Your first tracks'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.takeException(), isNull);
      await _shot(tester, 'dj-$mode');
    }
    await f.library.setTheme('paper');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dj-surface')), findsNothing);
    expect(find.text('Yam DJ'), findsOneWidget);
  });

  testWidgets('Yam DJ listening style and recommendation evidence', (tester) async {
    final f = await _start(tester, const Size(390, 844));
    await tester.tap(find.text('Mixes'));
    await tester.pumpAndSettle();
    final before = f.player.order.songs.map((s) => s.id).toList();
    final playingBefore = f.player.playing;
    await tester.ensureVisible(find.byType(DropdownButtonFormField<String>).last);
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discover more').last);
    await tester.pumpAndSettle();
    expect(f.player.djDiscovery, 'discover');
    expect(f.player.order.songs.map((s) => s.id), before);
    expect(f.player.playing, playingBefore);
    expect(f.api.djRequests.last['discovery'], 'discover');
    final previewRequests = f.api.djRequests.length;
    expect(find.text('Your first tracks'), findsOneWidget);
    expect(find.text('First Light'), findsOneWidget);
    await tester.ensureVisible(find.text('Play DJ'));
    await _shot(tester, 'dj-preview');
    await tester.tap(find.text('Play DJ'));
    await tester.pumpAndSettle();
    expect(f.api.djRequests.length, previewRequests);
    expect(find.text('In this session'), findsOneWidget);
    await _shot(tester, 'dj-active');
    expect(f.player.order.songs.map((s) => s.id), [0, 1, 2, 3, 4, 5]);
    expect(f.player.current?.id, 0);
    expect(f.player.djReason(0), ['Outside your recent listening rotation.']);
    await tester.tap(find.descendant(
      of: find.byKey(const ValueKey('floating-mini-player')),
      matching: find.text('First Light'),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Why this song?'));
    await tester.pumpAndSettle();
    expect(find.text('Outside your recent listening rotation.'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await f.player.start([f.library.catalogue.songs[1]!]);
    await tester.pumpAndSettle();
    expect(f.player.djReason(0), isEmpty);
    await f.player.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('Replay shows recorded listening and switches report periods', (
    tester,
  ) async {
    await _start(tester, const Size(390, 844));
    await tester.scrollUntilVisible(find.text('Yam Replay'), 180,
      scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Yam Replay'));
    await tester.pumpAndSettle();
    expect(find.text('Recorded plays'), findsOneWidget);
    expect(find.text('2026-12-21 – 2026-12-27 · UTC'), findsOneWidget);
    await tester.tap(find.text('Last 30 days'));
    await tester.pumpAndSettle();
    expect(find.text('2026-11-28 – 2026-12-27 · UTC'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A revoked session closes the entire previous profile', (
    tester,
  ) async {
    final f = await _start(tester, const Size(390, 844), connected: false);
    f.connect();
    await f.library.setTheme('paper');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Play mix'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Alex'), findsOneWidget);
    unawaited(f.library.logout(expired: true));
    await tester.pumpAndSettle();
    expect(f.player.current, isNull);
    expect(f.player.playing, isFalse);
    expect(find.text('Server address'), findsOneWidget);
    expect(find.text('Alex'), findsNothing);
    expect(find.textContaining('expired'), findsOneWidget);
  });

  for (final size in [
    const Size(320, 568),
    const Size(844, 390),
    const Size(1024, 1366),
  ]) {
    testWidgets('Adapts to $size', (tester) async {
      final f = await _start(tester, size);
      await tester.ensureVisible(find.text('Play mix'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Play mix'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('First Light').last);
      await tester.pumpAndSettle();
      await _shot(tester, 'playing-${size.width}');
      unawaited(f.player.stop());
      await tester.pumpAndSettle();
      expect(f.player.playing, isFalse);
    });
  }
}
