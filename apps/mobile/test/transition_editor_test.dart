import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';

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
    // Decimated synthetic diagnostic pulses, not music or a copied waveform.
    return {'edge': path.split('=').last, 'duration': 12,
      'peaks': List.generate(96, (i) => .08 + .7 * math.exp(-((i + (path.endsWith('intro') ? 1 : 0)) % 4) * .85))};
  }
}

Song song(int id) => Song.fromJson({...tone(id).toJson(), 'bpm': 120,
  'musical_key': 'C major', 'pulse': .8, 'energy': .5, 'loudness_db': -18});

Future<void> capture(WidgetTester tester, String name) async {
  final folder = Platform.environment['YAM_EDITOR_SCREENSHOTS'];
  if (folder == null) return;
  await tester.runAsync(() async {
    final frame = tester.renderObject<RenderRepaintBoundary>(find.byKey(const Key('editor-capture')));
    final image = await frame.toImage(pixelRatio: 1.75);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$folder/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  test('Editor duration math, malformed waveforms and persisted pair validation', () {
    expect(transitionSeconds(2, TransitionUnit.bars, 120), 4);
    expect(transitionSeconds(5, TransitionUnit.beats, 120), 2.5);
    expect(transitionSeconds(1, TransitionUnit.beats, null), isNull);
    expect(TransitionPolicy.parse({'preset': 'custom', 'ms': 10001}), isNull);
    expect(TransitionPolicy.parse({'preset': 'custom', 'ms': 8000})?.overlap.inSeconds, 8);
    expect(WaveformEnvelope.parse({'edge': 'intro', 'duration': 12, 'peaks': [1.01]}, 'intro'), isNull);
    expect(WaveformEnvelope.parse({'edge': 'intro', 'duration': 99, 'peaks': [0]}, 'intro'), isNull);
    expect(WaveformEnvelope.parse({'edge': 'intro', 'duration': 12, 'peaks': [0]}, 'outro'), isNull);
  });

  testWidgets('Native editor opens from real Now Playing, saves the queue and rejects stale queue', (tester) async {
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

    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue);
    if (Platform.environment['YAM_EDITOR_SCREENSHOTS'] != null) {
      await tester.runAsync(() async {
        final fonts = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
        for (final (name, path) in [
          ('Roboto', '$fonts/Roboto-Regular.ttf'),
          ('Roboto', '$fonts/Roboto-Bold.ttf'),
          ('MaterialIcons', '$fonts/MaterialIcons-Regular.otf'),
        ]) {
          await ui.loadFontFromList(await File(path).readAsBytes(), fontFamily: name);
        }
      });
    }
    await tester.pumpWidget(RepaintBoundary(
      key: const Key('editor-capture'),
      child: YamApp(library, previewHome: yamSimulatorScreen('playing')),
    ));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Edit transition'), findsOneWidget);
    await tester.tap(find.byTooltip('Edit transition'));
    await tester.pumpAndSettle();
    expect(find.text('OUTGOING · END'), findsOneWidget);
    expect(find.text('INCOMING · START'), findsOneWidget);
    expect(find.textContaining('Local peaks'), findsOneWidget);
    expect(api.paths, ['waveform/1?edge=outro','waveform/2?edge=intro']);
    final label = find.text('OUTGOING · END');
    expect(Theme.of(tester.element(label)).brightness, Brightness.dark);
    expect(MediaQuery.disableAnimationsOf(tester.element(label)), isTrue);
    await capture(tester, 'android-transition-editor-dark');
    library.preview('glass-light');
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(label)).brightness, Brightness.light);
    await capture(tester, 'android-transition-editor-light');
    await tester.tap(find.widgetWithText(ChoiceChip, 'Custom'));
    await tester.pumpAndSettle();
    final amount = find.byKey(const ValueKey('transition-amount'));
    await tester.ensureVisible(amount);
    await tester.enterText(amount, '7.5');
    await tester.pumpAndSettle();
    final plan = find.text('Planned overlap: 7.50 s');
    await tester.scrollUntilVisible(plan, 100, scrollable: find.byType(Scrollable).first);
    expect(plan, findsOneWidget);
    final apply = find.widgetWithText(FilledButton, 'Apply to entire queue');
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(player.policy.overlap.inMilliseconds, 7500);
    expect(player.policy.preset, TransitionPreset.custom);
    expect(TransitionPolicy.parse((await store.transitions(key))['temporary'])?.overlap.inMilliseconds, 7500);
    expect(await store.transitions('b'*32), isEmpty);
    await tester.tap(find.byTooltip('Edit transition'));
    await tester.pumpAndSettle();
    expect(api.paths.length, 2);
    expect(tester.widget<TextField>(amount).controller?.text, '7.5');
    player.repeat(); // repeat all, still different adjacent song
    player.repeat(); // repeat-one; editor must not apply stale pair
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(apply, 100, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.textContaining('The next song changed'), findsOneWidget);
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
