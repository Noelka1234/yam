import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:yam/data/models.dart';
import 'package:yam/data/presence.dart';

void main() {
  test('presence sends only state and expires local display on errors', () async {
    final requests = <Json>[], displayed = <String?>[];
    var state = 'idle', fails = false;
    final presence = PlaybackPresence(
      label: 'Android',
      snapshot: () => {'state': state},
      show: displayed.add,
      send: (data) async {
        requests.add(data);
        if (fails) throw StateError('offline');
        return {'devices': [
          {'label': 'Browser', 'state': 'playing', 'track': {'title': 'Diagnostic tone'}},
        ]};
      },
      interval: const Duration(hours: 1),
    );
    addTearDown(presence.stop);
    presence.start();
    await Future<void>.delayed(Duration.zero);
    expect(requests.single['state'], 'idle');
    expect(requests.single['device'], matches(RegExp(r'^[a-f0-9]{32}$')));
    expect(displayed.last, 'Playing on another device · Browser · Diagnostic tone');
    state = 'paused';
    presence.changed();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(requests.last['state'], 'paused');
    fails = true;
    await presence.refresh();
    expect(displayed.last, isNull);
  });

  test('no stale update after stopping a profile', () async {
    final reply = Completer<Json>();
    final displayed = <String?>[];
    final presence = PlaybackPresence(
      label: 'Android',
      snapshot: () => {'state': 'idle'},
      show: displayed.add,
      send: (_) => reply.future,
    );
    presence.start();
    presence.stop();
    reply.complete({'devices': []});
    await Future<void>.delayed(Duration.zero);
    expect(displayed, isEmpty);
  });
}
