import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yam/data/client.dart';
import 'package:yam/data/device.dart';
import 'package:yam/data/library.dart';
import 'package:yam/data/models.dart';
import 'package:yam/main.dart';
import 'package:yam/playback/player.dart';

import 'helpers.dart';

class _LocalStore extends Fake implements DeviceStore {
  @override
  Future<void> forget() async {}
}

class _Files extends DeviceFiles {
  _Files(String key) : super(Directory.systemTemp, key);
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
  Future<Json> get(String path) async => path == 'mixes'
      ? mixes
      : {
          'tracks': [2, 1],
        };
  @override
  Future<Json> send(
    String path, {
    String method = 'POST',
    Json data = const {},
  }) async => {'play': 1, 'revision': 'abcd', 'id': 2};
}

class _AppFixture {
  final output = TestOutput();
  final api = _Client();
  late final player = YamPlayer(output);
  late final library = Library(_LocalStore(), player)..loading = false;
  void connect() {
    final files = _Files(api.person.key);
    library
      ..api = api
      ..files = files
      ..catalogue = api.collection
      ..profile = api.person
      ..daily = [
        for (final entry in (api.mixes['daily'] as List)) Mix.fromJson(entry),
      ]
      ..server = 'https://yam.example';
    player.attach(api, files, api.person, api.collection);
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
    ]) {
      await ui.loadFontFromList(
        await File(path).readAsBytes(),
        fontFamily: name,
      );
    }
  });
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
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final fixture = _AppFixture();
  if (connected) fixture.connect();
  addTearDown(fixture.dispose);
  await _fonts(tester);
  await tester.pumpWidget(
    RepaintBoundary(key: const Key('capture'), child: YamApp(fixture.library)),
  );
  await tester.pumpAndSettle();
  return fixture;
}

void main() {
  testWidgets(
    'Glass preview can be cancelled, saved and reset on a narrow phone',
    (tester) async {
      final f = await _start(tester, const Size(360, 740));
      Future<void> tap(Finder item) async {
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('Settings'));
      await tap(find.text('Liquid Glass'));
      await tap(find.text('Dark'));
      expect(f.library.previewTheme, 'glass-dark');
      expect(f.library.user.theme, 'paper');
      expect(
        Theme.of(tester.element(find.text('Dark'))).brightness,
        Brightness.dark,
      );
      await tap(find.text('Cancel'));
      expect(f.library.previewTheme, isNull);
      await tap(find.text('Liquid Glass'));
      await tap(find.text('Light'));
      await tap(find.text('Save appearance'));
      expect(f.library.user.theme, 'glass-light');
      expect(f.library.previewTheme, isNull);
      await tap(find.text('Reset to Liquid Glass'));
      expect(f.library.user.theme, 'glass');
    },
  );

  testWidgets('First launch asks for a server before showing credentials', (
    tester,
  ) async {
    await _start(tester, const Size(360, 740), connected: false);
    await _shot(tester, 'connect');
    expect(find.text('Server address'), findsOneWidget);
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
