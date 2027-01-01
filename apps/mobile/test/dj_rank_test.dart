import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yam/data/client.dart';
import 'package:yam/data/device.dart';
import 'package:yam/data/models.dart';
import 'package:yam/playback/player.dart';
import 'helpers.dart';

class _RankApi extends YamClient {
  _RankApi() : super(Uri.parse('https://yam.example'));
  final requests = <Json>[];
  final reply = Completer<Json>();
  @override
  Future<Json> send(String path, {String method = 'POST', Json data = const {}}) async {
    if (path == 'dj') return {'tracks':[1,2,3,4,5,6]};
    if (path == 'dj/plan') {
      requests.add(data);
      return reply.future;
    }
    return {'play':1,'revision':'revision'};
  }
}

Future<void> settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 3));
  }
}

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    for (final mode in ['rank','stale','malformed']) {
      test('Native DJ future rank on $platform: $mode', () async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final dir = await Directory.systemTemp.createTemp('yam-dj-rank');
        final api = _RankApi(), output = TestOutput();
        final player = YamPlayer(output);
        final songs = List.generate(7,(i) => tone(i+1));
        final catalogue = Catalogue(songs);
        player.attach(api,DeviceFiles(dir,'a'*32),
          Profile.fromJson({'name':'Test','profileKey':'a'*32}),catalogue);
        addTearDown(() async {
          if (!api.reply.isCompleted) api.reply.complete({'current':2,'ranked':[]});
          await player.stop();
          player.dispose();
          output.dispose();
          api.close();
          await dir.delete(recursive:true);
        });
        await player.startDj('auto',catalogue);
        await settle();
        expect(api.requests,hasLength(1));
        expect(api.requests.single,{
          'current':2,'choices':[3,4,5,6],'sections':false,
          'mood':'auto','discovery':'balanced',
        });
        expect(player.order.songs.map((s)=>s.id),[1,2,3,4,5,6]);
        if (mode=='stale') await player.start([songs.last]);
        api.reply.complete({'current':2,'ranked':[
          {'id':5,'reasons':['An actual preference reason']},
          {'id':mode=='malformed'?5:4,'reasons':[]},
          {'id':3,'reasons':[]},
          {'id':6,'reasons':[]},
        ]});
        await settle();
        if (mode=='rank') {
          expect(player.order.songs.map((s)=>s.id),[1,2,5,4,3,6]);
          expect(player.current?.id,1);
          expect(player.playing,isTrue);
          expect(player.policy.enabled,isFalse);
        } else if (mode=='stale') {
          expect(player.order.songs.map((s)=>s.id),[7]);
          expect(player.djMood,isNull);
        } else {
          expect(player.order.songs.map((s)=>s.id),[1,2,3,4,5,6]);
          expect(player.current?.id,1);
        }
      });
    }
  }
}
