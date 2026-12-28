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
  testWidgets('Android Smart setting is opt-in and persists one exclusive mode per profile', (tester) async {
    const key = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData({'yam.gapless.$key': true});
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    final store = DeviceStore();
    expect(await store.gapless(key), isTrue);
    expect(await store.smartTransitions(key), isFalse);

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
    await tester.pumpWidget(YamApp(library));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    final gapless = find.widgetWithText(SwitchListTile, 'Gapless playback');
    final smart = find.widgetWithText(SwitchListTile, 'Smart transitions');
    expect(gapless, findsOneWidget);
    expect(smart, findsOneWidget);
    expect(tester.widget<SwitchListTile>(gapless).value, isTrue);
    expect(tester.widget<SwitchListTile>(smart).value, isFalse);
    await tester.ensureVisible(smart);
    await tester.tap(smart);
    await tester.pumpAndSettle();
    expect(player.smartTransitions, isTrue);
    expect(player.gapless, isFalse);
    expect(tester.widget<SwitchListTile>(smart).value, isTrue);
    expect(player.smartPreferences.strength, SmartStrength.balanced);
    expect(player.smartPreferences.maxSeconds, 6);
    final strong = find.widgetWithText(ChoiceChip, 'Strong');
    await tester.scrollUntilVisible(strong, 120, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(strong);
    await tester.tap(strong);
    await tester.pumpAndSettle();
    final slider = find.byKey(const ValueKey('smart-max-overlap'));
    await tester.scrollUntilVisible(slider, 100, scrollable: find.byType(Scrollable).first);
    final rect = tester.getRect(slider);
    await tester.tapAt(Offset(rect.left + rect.width * .25, rect.center.dy));
    await tester.pumpAndSettle();
    expect(player.smartPreferences.strength, SmartStrength.strong);
    expect(player.smartPreferences.maxSeconds, lessThan(6));
    final saved = await DeviceStore().smartPreferences(key);
    expect(saved.strength, SmartStrength.strong);
    expect(saved.maxSeconds, player.smartPreferences.maxSeconds);
    expect((await DeviceStore().smartPreferences('b'*32)).maxSeconds, 6);
    // The full Settings list is lazy: bringing Smart into view may unmount
    // Gapless above it. Scroll back before inspecting or tapping that tile.
    await tester.scrollUntilVisible(gapless, -120, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(gapless).value, isFalse);
    final reopened = DeviceStore();
    expect(await reopened.smartTransitions(key), isTrue);
    expect(await reopened.gapless(key), isFalse);
    expect(await reopened.smartTransitions('b' * 32), isFalse);
    await tester.ensureVisible(gapless);
    await tester.tap(gapless);
    await tester.pumpAndSettle();
    expect(await reopened.gapless(key), isTrue);
    expect(await reopened.smartTransitions(key), isFalse);
    expect(player.smartTransitions, isFalse);
    expect(player.gapless, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
