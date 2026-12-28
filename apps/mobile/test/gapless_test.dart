import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yam/data/client.dart';
import 'package:yam/data/device.dart';
import 'package:yam/data/models.dart';
import 'package:yam/playback/output.dart';
import 'package:yam/playback/player.dart';
import 'package:yam/playback/queue.dart';

import 'helpers.dart';

class _LocalFiles extends DeviceFiles {
  _LocalFiles(super.base, super.profileKey);
  final cached = <int, File>{};
  @override
  File? audio(int id) => cached[id];
}

class _Api extends YamClient {
  _Api() : super(Uri.parse('https://yam.example'));
  final sent = <(String, Json)>[];
  @override
  Future<Json> send(String path, {String method = 'POST', Json data = const {}}) async {
    sent.add((path, data));
    return {'play': sent.length, 'revision': 'revision'};
  }
}

Future<void> settle() async {
  for (int i = 0; i < 10; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 3));
  }
}

void main() {
  test('Android native prepared track advances without reopening and preserves controls', () async {
    final folder = await Directory.systemTemp.createTemp('yam-gapless-test');
    final files = _LocalFiles(folder, 'a' * 32);
    final output = TestGaplessOutput();
    final player = YamPlayer(output);
    final api = _Api();
    final profile = Profile.fromJson({'name': 'Test', 'profileKey': 'a' * 32});
    final songs = List.generate(4, tone);
    addTearDown(() async {
      await player.stop();
      player.dispose();
      output.dispose();
      api.close();
      await folder.delete(recursive: true);
    });
    player.attach(api, files, profile, Catalogue(songs));
    expect(player.gapless, isFalse);
    await player.start(songs);
    await settle();
    expect(output.nextSource, isNull);
    player.setGapless(true);
    await settle();
    expect((output.nextSource! as YamSource).id, songs[1].id);
    await player.pause();
    await player.seek(const Duration(seconds: 9));
    expect(player.position.inSeconds, 9);
    expect(player.playing, isFalse);
    await player.play();
    await settle();
    output.nativeAdvance();
    await settle();
    expect(output.loads, 1);
    expect(player.current, songs[1]);
    expect(player.playing, isTrue);
    expect(player.position, Duration.zero);
    expect(player.mediaItem.value?.id, songs[1].id.toString());
    expect((output.nextSource! as YamSource).id, songs[2].id);
    expect(api.sent.any((request) => request.$2['outcome'] == 'finish'), isTrue);
    player.move(3, 2);
    await settle();
    expect((output.nextSource! as YamSource).id, songs[3].id);
    player.setGapless(false);
    await settle();
    expect(output.nextSource, isNull);
    expect(player.current, songs[1]);
    expect(output.loads, 1);
    await player.skipToNext();
    await settle();
    expect(player.current, songs[3]);
    expect(output.loads, 2);
    expect(output.nextSource, isNull);
  });

  test('Offline downloaded pair, repeat-one and fallback on a failed preload', () async {
    final folder = await Directory.systemTemp.createTemp('yam-gapless-local-test');
    final files = _LocalFiles(folder, 'b' * 32);
    final output = TestGaplessOutput();
    final player = YamPlayer(output);
    final profile = Profile.fromJson({'name': 'Test', 'profileKey': 'b' * 32});
    final songs = List.generate(2, tone);
    for (final song in songs) {
      // The controllable output does not decode media; only file existence
      // is tested, not any protected recording.
      files.cached[song.id] = await File('${folder.path}/${song.id}.wav').writeAsBytes([0]);
    }
    addTearDown(() async {
      await player.stop();
      player.dispose();
      output.dispose();
      await folder.delete(recursive: true);
    });
    player.attach(null, files, profile, Catalogue(songs));
    player.setGapless(true);
    await player.start(songs);
    await settle();
    expect(output.source, isNot(isA<YamSource>()));
    expect(output.nextSource, isNotNull);
    output.nativeAdvance();
    await settle();
    expect(player.current, songs.last);
    expect(output.loads, 1);
    expect(output.nextSource, isNull);
    player.repeat();
    player.repeat();
    expect(player.order.repeat, Repeat.one);
    await settle();
    expect(output.nextSource, isNotNull);
    output.nativeAdvance();
    await settle();
    expect(player.current, songs.last);
    expect(output.loads, 1);
    player.repeat();
    await settle();
    expect(output.nextSource, isNull);
    output.failPreload = true;
    await player.start(songs);
    await settle();
    expect(output.nextSource, isNull);
    expect(player.playing, isTrue);
    output.nativeAdvance();
    await settle();
    expect(player.current, songs.last);
    expect(output.loads, 3);
    await player.detach();
    expect(output.nextSource, isNull);
  });
}
