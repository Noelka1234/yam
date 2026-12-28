import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:just_audio/just_audio.dart';
// The platform's own in-memory store is a transitive test helper, not a
// new runtime dependency or device/plugin access.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:yam/data/device.dart';
import 'package:yam/data/library.dart';
import 'package:yam/data/models.dart';
import 'package:yam/data/transitions.dart';
import 'package:yam/main.dart';
import 'package:yam/playback/output.dart';
import 'package:yam/playback/player.dart';

import 'helpers.dart';

// UI-only capability fake. The actual dual-deck implementation is exercised
// against two independently clocked outputs in smart_transition_test.dart.
class _WidgetOutput extends TestGaplessOutput implements SmartOutput {
  @override
  bool get supportsSmartTransitions => true;
  @override
  Future<bool> prepareSmart(AudioSource current, AudioSource? next, Duration overlap) =>
      prepareNext(current, next);
}

void main() {
  testWidgets('Android settings leave transitions to individual lists and ignore legacy pairs', (tester) async {
    const key = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData({'yam.gapless.$key': true,
          'yam.transition-pairs.$key': '{"1:2":{"preset":"custom","ms":2500}}'});
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    final store = DeviceStore();
    expect(await store.gapless(key), isTrue);
    expect(await store.transitions(key), isEmpty);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final output = _WidgetOutput();
    final player = YamPlayer(output);
    player.setGapless(await store.gapless(key));
    final library = Library(store, player)
      ..profile = Profile.fromJson({'name': 'Smart', 'profileKey': key})
      ..loading = false
      ..offline = true
      ..server = 'Local library';
    addTearDown(() {
      library.dispose();
      player.dispose();
      output.dispose();
    });
    final files = DeviceFiles(Directory.systemTemp, key);
    final tracks = Catalogue([tone(1), tone(2)]);
    player.attach(null, files, library.user, tracks);
    await tester.pumpWidget(YamApp(library));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    final gapless = find.widgetWithText(SwitchListTile, 'Gapless playback');
    final smart = find.widgetWithText(SwitchListTile, 'Smart transitions');
    expect(gapless, findsOneWidget);
    expect(smart, findsNothing);
    expect(tester.widget<SwitchListTile>(gapless).value, isTrue);
    await library.saveTransitions(key, 'playlist:7',
        const TransitionPolicy(TransitionPreset.auto));
    expect(player.policyFor('playlist:7').enabled, isTrue);
    expect(player.policyFor('playlist:8').enabled, isFalse);
    expect(player.policy.enabled, isFalse);
    final data = await store.transitions(key);
    expect(await store.transitions('b' * 32), isEmpty);
    expect(data['lists']['playlist:7']['preset'], 'auto');
    final restored = Profile.fromJson({'name':'Listener', 'profileKey':key,
      'playbackRevision':'current', 'playback':{'queue':[1,2], 'index':0}});
    player.attach(null, files, restored, tracks);
    player.restorePolicies(key, {...data, 'revision':'old','scope':'playlist:7'});
    expect(player.policy.enabled, isFalse);
    player.restorePolicies(key, {...data, 'revision':'current','scope':'playlist:7'});
    expect(player.policy.preset, TransitionPreset.auto);
    player.shuffle();
    player.repeat();
    expect(player.policy.preset, TransitionPreset.auto);
    player.add(tone(3));
    expect(player.policy.enabled, isFalse);
    expect(player.policyFor('playlist:7').enabled, isTrue);
  });
}
