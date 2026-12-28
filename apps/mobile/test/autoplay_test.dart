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
  final requests = <(String, Json)>[];
  Completer<Json>? pending;
  @override
  Future<Json> send(String path, {String method = 'POST', Json data = const {}}) async {
    requests.add((path, data));
    if (path.startsWith('autoplay/')) {
      if (pending != null) return pending!.future;
      return {'seed': int.parse(path.split('/').last), 'tracks': [1, 2, 3, 3, 999, 4]};
    }
    return {'play': requests.length, 'revision': 'revision'};
  }
}

Future<void> settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 3));
  }
}

void main() {
  test('Natural ordinary end adds only unique, eligible local catalogue recommendations', () async {
    final folder = await Directory.systemTemp.createTemp('yam-autoplay');
    final api = _Api(), output = TestOutput();
    final player = YamPlayer(output);
    final files = DeviceFiles(folder, 'a' * 32);
    final songs = List.generate(5, (i) => tone(i + 1));
    addTearDown(() async {
      await player.stop();
      player.dispose();
      output.dispose();
      api.close();
      await folder.delete(recursive: true);
    });
    player.attach(api, files, Profile.fromJson({'name':'Test','profileKey':'a'*32}), Catalogue(songs));
    await player.start(songs.take(2).toList());
    await settle();
    output.complete();
    await settle();
    expect(player.current?.id, 2);
    expect(api.requests.where((r) => r.$1.startsWith('autoplay/')), isEmpty);
    output.complete();
    await settle();
    expect(player.current?.id, 3);
    expect(player.order.songs.map((s) => s.id), [1, 2, 3, 4]);
    final request = api.requests.singleWhere((r) => r.$1.startsWith('autoplay/'));
    expect(request.$1, 'autoplay/2');
    expect(request.$2['exclude'], [1, 2]);
  });

  test('Disabled autoplay, repeat and stale response never override playback', () async {
    final folder = await Directory.systemTemp.createTemp('yam-autoplay-cancel');
    final api = _Api(), output = TestOutput();
    final player = YamPlayer(output);
    final files = DeviceFiles(folder, 'b' * 32);
    final songs = List.generate(5, (i) => tone(i + 1));
    addTearDown(() async {
      await player.stop();
      player.dispose();
      output.dispose();
      api.close();
      await folder.delete(recursive: true);
    });
    player.attach(api, files, Profile.fromJson({'name':'Test','profileKey':'b'*32}), Catalogue(songs));
    player.setAutoplay(false);
    await player.start([songs.first]);
    await settle();
    output.complete();
    await settle();
    expect(player.playing, isFalse);
    expect(api.requests.where((r) => r.$1.startsWith('autoplay/')), isEmpty);
    player.setAutoplay(true);
    player.repeat();
    await player.start([songs.first]);
    await settle();
    output.complete();
    await settle();
    expect(player.playing, isTrue);
    expect(api.requests.where((r) => r.$1.startsWith('autoplay/')), isEmpty);
    player.repeat();
    player.repeat();
    api.pending = Completer<Json>();
    await player.start([songs.first]);
    await settle();
    output.complete();
    await settle();
    expect(api.requests.where((r) => r.$1.startsWith('autoplay/')), hasLength(1));
    await player.start([songs.last]);
    await settle();
    api.pending!.complete({'seed':1, 'tracks':[2,3]});
    await settle();
    expect(player.current?.id, 5);
    expect(player.order.songs.map((s) => s.id), [5]);
  });
}
