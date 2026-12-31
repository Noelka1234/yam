import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:yam/data/client.dart';
import 'package:yam/data/device.dart';
import 'package:yam/data/models.dart';
import 'package:yam/playback/player.dart';
import 'helpers.dart';

class _Api extends YamClient {
  _Api() : super(Uri.parse('https://yam.example'));
  final refills = <Json>[];
  final reply = Completer<Json>();
  @override
  Future<Json> send(String path, {String method = 'POST', Json data = const {}}) async {
    if (path == 'dj') {
      if (!data.containsKey('seed')) return {'tracks': [1, 2]};
      refills.add(data);
      return reply.future;
    }
    return {'play': 1, 'revision': 'revision'};
  }
}

Future<void> settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 3));
  }
}

void main() {
  for (final mode in ['advance', 'pause', 'replace', 'empty', 'error']) {
    test('Shared DJ survives slow refill at queue end: $mode', () async {
      final folder = await Directory.systemTemp.createTemp('yam-dj');
      final api = _Api(), output = TestOutput();
      final player = YamPlayer(output);
      final songs = List.generate(5, (i) => tone(i + 1));
      final catalogue = Catalogue(songs);
      addTearDown(() async {
        if (!api.reply.isCompleted) api.reply.complete({'tracks': []});
        await player.stop();
        player.dispose();
        output.dispose();
        api.close();
        await folder.delete(recursive: true);
      });
      player.attach(api, DeviceFiles(folder, 'a' * 32),
          Profile.fromJson({'name':'Test','profileKey':'a'*32}), catalogue);
      // The DJ is an explicitly selected session, independent of ordinary autoplay.
      player.setAutoplay(false);
      await player.startDj('chill', catalogue, discovery: 'discover', mixTransitions: true);
      expect(player.policy.enabled, isFalse); // Unsupported output uses standard playback.
      await settle();
      expect(api.refills, hasLength(1));
      expect(api.refills.single, {'mood':'chill','discovery':'discover','seed':2,'exclude':[1, 2]});
      output.complete();
      await settle();
      expect(player.current?.id, 2);
      output.complete();
      await settle();
      expect(player.djMood, 'chill');
      expect(player.busy, isTrue);
      expect(api.refills, hasLength(1));
      if (mode == 'pause') await player.pause();
      if (mode == 'replace') await player.start([songs.last]);
      if (mode == 'error') {
        api.reply.completeError(const Failure('Offline'));
      } else {
        api.reply.complete({'tracks': mode == 'empty' ? [] : [2,3,3,999,4]});
      }
      await settle();
      if (mode == 'advance') {
        expect(player.current?.id, 3);
        expect(player.order.songs.map((s) => s.id), [1, 2, 3, 4]);
        expect(player.playing, isTrue);
        expect(player.djMood, 'chill');
      } else if (mode == 'replace') {
        expect(player.current?.id, 5);
        expect(player.order.songs.map((s) => s.id), [5]);
        expect(player.playing, isTrue);
        expect(player.djMood, isNull);
      } else {
        expect(player.current?.id, 2);
        expect(player.order.songs.map((s) => s.id), [1, 2]);
        expect(player.playing, isFalse);
        expect(player.djMood, isNull);
      }
    });
  }
}
