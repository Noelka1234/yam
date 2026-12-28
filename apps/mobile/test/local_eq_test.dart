import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yam/data/models.dart';
import 'package:yam/playback/output.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/local_eq');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final profile = CurveSettings(true, [1, 2, 3, 0, -2, 4, 0, 0, -1, 2]);
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('ten bands apply to two decoder sessions independently', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'supported' || call.method == 'set' ? true : null;
    });
    final eq = LocalEqController(channel: channel, android: true);
    expect(await eq.configure(profile), true);
    final first = eq.newOwner(), second = eq.newOwner();
    await eq.bind(first, 111);
    await eq.bind(second, 112);
    final sets = calls.where((c) => c.method == 'set').toList();
    expect(sets.length, 2);
    expect(sets[0].arguments, {'owner': first, 'session': 111, 'bands': profile.bands});
    expect(sets[1].arguments, {'owner': second, 'session': 112, 'bands': profile.bands});
    expect(await eq.configure(CurveSettings(false, profile.bands)), false);
    expect(calls.last.method, 'clear');
  });

  test('unsupported native effect falls back to original server path', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => call.method == 'supported' ? false : null);
    final eq = LocalEqController(channel: channel, android: true);
    expect(await eq.configure(profile), false);
    expect(eq.enabled, false);
  });

  test('failed standby session does not release active EQ and next load falls back', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'supported') return true;
      if (call.method == 'set') return call.arguments['session'] == 111;
      return null;
    });
    final eq = LocalEqController(channel: channel, android: true);
    final first = eq.newOwner(), second = eq.newOwner();
    expect(await eq.configure(profile), true);
    await eq.bind(first, 111);
    await expectLater(eq.bind(second, 112), throwsA(isA<Failure>()));
    expect(calls.last.method, 'release');
    expect(calls.last.arguments, {'owner': second});
    expect(await eq.configure(profile), false);
  });
}
