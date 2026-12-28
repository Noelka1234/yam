import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:just_audio/just_audio.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:yam/data/client.dart';
import 'package:yam/data/device.dart';
import 'package:yam/data/library.dart';
import 'package:yam/data/models.dart';
import 'package:yam/data/transitions.dart';
import 'package:yam/main.dart';
import 'package:yam/playback/output.dart';
import 'package:yam/playback/player.dart';
import 'package:yam/ui/shell.dart';

import 'helpers.dart';

class _WidgetOutput extends TestGaplessOutput implements SmartOutput {
  @override
  bool get supportsSmartTransitions => true;
  @override
  Future<bool> prepareSmart(AudioSource current, AudioSource? next, Duration overlap) => prepareNext(current, next);
}

class _Api extends YamClient {
  _Api() : super(Uri.parse('https://yam.example'));
  final paths = <String>[];
  @override
  Future<Json> get(String path) async {
    paths.add(path);
    if (!path.startsWith('waveform/')) throw StateError('Unexpected path: $path');
    return {'edge': path.split('=').last, 'duration': 12, 'peaks': [.1, .6, .2, .8]};
  }
}

Song song(int id) => Song.fromJson({...tone(id).toJson(), 'bpm': 120,
  'musical_key': 'C major', 'pulse': .8, 'energy': .5, 'loudness_db': -18});

void main() {
  test('Editor duration math, malformed waveforms and persisted pair validation', () {
    expect(transitionSeconds(2, TransitionUnit.bars, 120), 4);
    expect(transitionSeconds(5, TransitionUnit.beats, 120), 2.5);
    expect(transitionSeconds(1, TransitionUnit.beats, null), isNull);
    expect(PairTransition.parse({'preset': 'custom', 'ms': 10001}), isNull);
    expect(PairTransition.parse({'preset': 'custom', 'ms': 8000})?.overlap.inSeconds, 8);
    expect(WaveformEnvelope.parse({'edge': 'intro', 'duration': 12, 'peaks': [1.01]}, 'intro'), isNull);
    expect(WaveformEnvelope.parse({'edge': 'intro', 'duration': 99, 'peaks': [0]}, 'intro'), isNull);
    expect(WaveformEnvelope.parse({'edge': 'intro', 'duration': 12, 'peaks': [0]}, 'outro'), isNull);
  });

  test('Waveforms use the authenticated local server, cache once and never fetch offline', () async {
    const key = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final api = YamClient(Uri.parse('http://127.0.0.1:${server.port}'), session: 'diagnostic', profileKey: key);
    final output = _WidgetOutput();
    final player = YamPlayer(output);
    final library = Library(DeviceStore(), player)
      ..api = api
      ..profile = Profile.fromJson({'name': 'Alex', 'profileKey': key});
    var requests = 0;
    server.listen((request) async {
      requests++;
      expect(request.uri.path, '/api/waveform/1');
      expect(request.uri.queryParameters['edge'], 'outro');
      expect(request.cookies.single.value, 'diagnostic');
      expect(request.headers.value('X-Yam-Profile'), key);
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'edge': 'outro', 'duration': 12, 'peaks': [.3, .7]}));
      await request.response.close();
    });
    addTearDown(() async {
      library.dispose(); player.dispose(); output.dispose();
      await server.close(force: true);
    });
    final result = await (library.waveform(song(1), 'outro', key));
    expect(result?.peaks, [.3, .7]);
    expect(await library.waveform(song(1), 'outro', key), same(result));
    library.offline = true;
    expect(await library.waveform(song(1), 'outro', key), same(result));
    expect(await library.waveform(song(2), 'intro', key), isNull);
    expect(await library.waveform(song(1), 'outro', 'b'*32), isNull);
    expect(requests, 1);
  });

  testWidgets('Native editor opens from real Now Playing, saves the pair and rejects stale queue', (tester) async {
    const key = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.withData({});
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    final store = DeviceStore(), output = _WidgetOutput();
    final player = YamPlayer(output);
    final api = _Api();
    final profile = Profile.fromJson({
      'name': 'Editor', 'profileKey': key, 'theme': 'glass-dark',
      'playback': {'queue': [1,2,3], 'index': 0, 'position': 0},
    });
    final catalogue = Catalogue([song(1), song(2), song(3)]);
    final files = DeviceFiles(Directory.systemTemp, key);
    final library = Library(store, player)
      ..profile = profile ..catalogue = catalogue ..loading = false ..api = api ..files = files;
    player.attach(api, files, profile, catalogue);
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() { library.dispose(); player.dispose(); output.dispose(); });

    await tester.pumpWidget(YamApp(library, previewHome: yamSimulatorScreen('playing')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Edit transition'), findsOneWidget);
    await tester.tap(find.byTooltip('Edit transition'));
    await tester.pumpAndSettle();
    expect(find.text('OUTGOING · END'), findsOneWidget);
    expect(find.text('INCOMING · START'), findsOneWidget);
    expect(find.textContaining('Local peaks'), findsOneWidget);
    expect(api.paths, ['waveform/1?edge=outro','waveform/2?edge=intro']);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Custom'));
    await tester.pumpAndSettle();
    final amount = find.byKey(const ValueKey('transition-amount'));
    await tester.ensureVisible(amount);
    await tester.enterText(amount, '7.5');
    await tester.pumpAndSettle();
    expect(find.text('Planned overlap: 7.50 s'), findsOneWidget);
    final apply = find.widgetWithText(FilledButton, 'Apply to next transition');
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(player.pairTransition(1, 2)?.overlap.inMilliseconds, 7500);
    expect(player.smartTransitions, isFalse);
    expect((await store.pairTransitions(key))['1:2']?.overlap.inMilliseconds, 7500);
    expect(await store.pairTransitions('b'*32), isEmpty);
    await tester.tap(find.byTooltip('Edit transition'));
    await tester.pumpAndSettle();
    expect(api.paths.length, 2);
    expect(tester.widget<TextField>(amount).controller?.text, '7.5');
    player.repeat(); // repeat all, still different adjacent song
    player.repeat(); // repeat-one; editor must not apply stale pair
    await tester.pumpAndSettle();
    expect(find.textContaining('The next song changed'), findsOneWidget);
    await tester.ensureVisible(apply);
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
