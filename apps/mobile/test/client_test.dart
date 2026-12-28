import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' show UriAudioSource;
import 'package:yam/data/client.dart';
import 'package:yam/data/device.dart';
import 'package:yam/data/models.dart';
import 'package:yam/playback/output.dart';
import 'package:yam/playback/player.dart';
import 'package:yam/playback/queue.dart';

import 'helpers.dart';

void main() {
  test('catalogue uses server album identity and preserves it offline', () {
    final first = Song.fromJson({
      ...tone(1).toJson(),
      'album': 'Midnight',
      'album_artist': 'Example',
      'album_id': 'same-release',
      'album_title': 'Midnight',
      'album_display_artist': 'Example',
    });
    final second = Song.fromJson({
      ...tone(2).toJson(),
      'album': 'MIDNIGHT',
      'album_artist': 'Example feat. Guest',
      'album_id': 'same-release',
      'album_title': 'Midnight',
      'album_display_artist': 'Example',
    });
    final other = Song.fromJson({
      ...first.toJson(),
      'id': 3,
      'album_id': 'another-release',
    });
    final cached = Song.fromJson(second.toJson());
    final catalogue = Catalogue([first, cached, other]);
    expect(catalogue.albums.length, 2);
    expect(catalogue.albums[first.albumKey]!.map((t) => t.id).toSet(), {1, 2});
    expect(cached.albumDisplayArtist, 'Example');
  });

  test('artist collections include collaborations and survive offline caching', () {
    final solo = Song.fromJson({...tone(0).toJson(), 'id': 1, 'artist': 'Example', 'artist_names': ['Example']});
    final collab = Song.fromJson({...solo.toJson(), 'id': 2, 'artist': 'Example/Guest', 'artist_names': ['Example', 'Guest']});
    final band = Song.fromJson({...solo.toJson(), 'id': 3, 'artist': 'AC/DC', 'artist_names': ['AC/DC']});
    final cached = Song.fromJson(collab.toJson());
    final catalogue = Catalogue([solo, cached, band]);
    expect(catalogue.artists.keys.toSet(), {'Example', 'Guest', 'AC/DC'});
    expect(catalogue.artists['Example']!.map((t) => t.id).toSet(), {1, 2});
    expect(catalogue.artists['Guest']!.single.artist, 'Example/Guest');
  });

  test('cached artwork reads as bytes even without a server', () async {
    final root = await Directory.systemTemp.createTemp('yam-cover-test');
    addTearDown(() => root.delete(recursive: true));
    final files = DeviceFiles(root, '0' * 32);
    final art = '${'a' * 64}.png';
    await files.folder.create(recursive: true);
    final sample = [137, 80, 78, 71, 13, 10, 26, 10];
    await File('${files.folder.path}/$art').writeAsBytes(sample);
    expect(await files.coverBytes(null, art), sample);
    expect(await files.coverBytes(null, null), isNull);
  });

  test('private IPv4 and IPv6, hostnames, malformed addresses', () {
    expect(
      serverOrigin('192.168.0.202:8040').origin,
      'http://192.168.0.202:8040',
    );
    expect(serverOrigin('[::1]:8080').origin, 'http://[::1]:8080');
    expect(serverOrigin('yam.local').origin, 'http://yam.local');
    expect(
      serverOrigin('music.example.org:8443').origin,
      'https://music.example.org:8443',
    );
    for (final value in [
      'https://x@y.example',
      'http://public.example',
      'https://music.example/app',
      'https://x#a',
      'https://x?a',
      'http://',
      'file://x',
      'http://172.32.0.2',
      '127.0.0.1:80000',
      'a b',
    ]) {
      expect(() => serverOrigin(value), throwsA(isA<Failure>()), reason: value);
    }
  });

  test('HTTP redirects never receive session credentials', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = YamClient(
      Uri.parse('http://127.0.0.1:${server.port}'),
      session: 'local-test',
    );
    addTearDown(() async {
      client.close();
      await server.close(force: true);
    });
    int requests = 0;
    server.listen((request) async {
      requests++;
      expect(request.uri.path, '/api/me');
      expect(request.cookies.single.value, 'local-test');
      await request.response.redirect(Uri.parse('/somewhere'));
    });
    await expectLater(client.profile(), throwsA(isA<Failure>()));
    expect(requests, 1);
  });

  test('shuffle covers queue positions once, previous follows history and edits retain the active track', () {
    final q = PlayOrder(random: Random(42));
    q.replace([tone(0), tone(1), tone(2), tone(0)], 1);
    q.setShuffle(true);
    final visited = [q.index];
    for (int i = 1; i < q.songs.length; i++) {
      q.index = q.next(automatic: true)!;
      visited.add(q.index);
    }
    expect(visited.toSet(), {0, 1, 2, 3});
    expect(q.next(automatic: true), isNull);
    expect(q.next(step: -1), visited[2]);
    q.repeat = Repeat.one;
    expect(q.next(automatic: true), q.index);
    q.repeat = Repeat.all;
    expect(q.next(automatic: true), 1);
    final previous = q.songs[q.next(step: -1)!];
    final active = q.current;
    q.move(0, 3);
    expect(q.current, same(active));
    q.add(tone(5), next: true);
    expect(q.songs[q.next()!].id, 5);
    q.remove(q.next()!);
    expect(q.songs[q.next(step: -1)!], same(previous));
    q.repeat = Repeat.off;
    expect(q.next(automatic: true), isNull);
    expect(q.current, same(active));
  });

  const base = String.fromEnvironment('YAM_TEST_URL');
  test(
    'Yam account, API ranges, offline playback, playlists and mix feedback',
    () async {
      final uri = serverOrigin(base);
      expect(uri.host, '127.0.0.1');
      final api = YamClient(uri);
      final temporary = await Directory.systemTemp.createTemp('yam-fixture');
      final out = TestOutput();
      final player = YamPlayer(out);
      addTearDown(() async {
        player.dispose();
        out.dispose();
        api.close();
        await temporary.delete(recursive: true);
      });
      expect((await api.inspect())['setup'], isTrue);
      await api.signIn(
        name: 'Mobile',
        password: 'isolated-password',
        key: 'test-only-key',
        setup: true,
      );
      final user = await api.profile();
      final songs = await api.catalogue(size: 4);
      expect(songs.songs.length, 18);
      final picks = songs.songs.values.toList();
      final first = picks.first;
      final id = first.id;
      final source = YamSource(
        api,
        id,
        convert: false,
        eq: false,
        offset: Duration.zero,
      );
      final range = await source.request(0, 4);
      expect(range.offset, 0);
      expect(range.contentLength, 4);
      expect(range.sourceLength, greaterThan(1000));
      expect((await range.stream.toList()).expand((a) => a), [82, 73, 70, 70]);
      await api.send('likes/$id', method: 'PUT');
      final pid = (await api.send(
        'playlists',
        data: {'name': 'On the go'},
      ))['id'];
      await api.send('playlists/$pid/tracks/$id', method: 'PUT');
      final saved = await api.profile();
      expect(saved.likes, {id});
      expect(saved.lists.single.tracks, [id]);
      expect((await api.get('mixes'))['daily'], hasLength(3));
      expect((await api.get('radio/$id'))['tracks'], isNot(contains(id)));
      final files = DeviceFiles(temporary, user.key);
      await files.download(api, first, convert: false, progress: (_) {});
      final restored = DeviceFiles(temporary, user.key);
      await restored.load();
      expect(restored.saved[id]?.title, first.title);
      final songFile = restored.audio(id)!;
      expect(await songFile.length(), range.sourceLength);
      player.attach(api, restored, user, songs);
      await player.start(picks);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(player.playing, isTrue);
      expect(out.source, isNot(isA<YamSource>()));
      await player.skipToNext();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(out.source, isA<YamSource>());
      await player.seek(const Duration(seconds: 11));
      await player.save();
      final resume = await api.profile();
      expect(resume.history.length, 2);
      expect(resume.resume['index'], 1);
      expect(resume.resume['position'], 11);
      out.complete();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(player.current?.id, picks[2].id);
      // Two real authenticated clients, same profile, already running players.
      final otherClient = YamClient(uri);
      final otherOut = TestOutput();
      final otherPlayer = YamPlayer(otherOut);
      addTearDown(() {
        otherPlayer.dispose();
        otherOut.dispose();
        otherClient.close();
      });
      await otherClient.signIn(name: 'Mobile', password: 'isolated-password', setup: false);
      otherPlayer.attach(otherClient, restored, await otherClient.profile(), songs);
      player.repeat();
      await player.seek(const Duration(milliseconds: 12375));
      await player.sendHandoff();
      expect(player.playing, isFalse);
      final transfer = await otherClient.get('handoff');
      expect(transfer['pending'], isTrue);
      expect(transfer['position'], 12.375);
      await otherPlayer.resumeHandoff(transfer, songs);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(otherPlayer.playing, isTrue);
      expect(otherPlayer.current?.id, player.current?.id);
      expect(otherPlayer.position, const Duration(milliseconds: 12375));
      expect(otherPlayer.order.songs.map((t) => t.id), player.order.songs.map((t) => t.id));
      expect(otherPlayer.order.repeat, Repeat.all);
      expect((await otherClient.get('handoff'))['pending'], isFalse);
      await otherPlayer.detach();
      final eq = CurveSettings(true, [5, 4, 3, 2, 1, 0, 0, 0, 0, -1]);
      await api.send('me', method: 'PUT', data: {'eq': eq.toJson()});
      final converted = YamSource(
        api,
        id,
        convert: true,
        eq: true,
        offset: const Duration(seconds: 1),
      );
      final audio = await converted.request();
      expect(audio.rangeRequestsSupported, isFalse);
      expect(audio.contentType, 'audio/mpeg');
      expect((await audio.stream.first).take(3), [73, 68, 51]);
      await player.detach();
      player.attach(null, restored, user, Catalogue(restored.saved.values));
      await player.start([first]);
      expect(player.playing, isTrue);
      expect(out.source, isNot(isA<YamSource>()));
      await player.detach();
      user.eq = eq;
      player.attach(api, restored, user, songs);
      await player.start([first]);
      expect(out.source, isA<YamSource>());
      out.failures.add(null);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(out.source, isNot(isA<YamSource>()));
      expect(player.playing, isTrue);
      // Preview with the real local API without touching playback or history.
      await player.save();
      final beforeDj = await api.profile();
      final beforeQueue = player.order.songs.map((t) => t.id).toList();
      final plan = await player.previewDj('focus', songs, discovery: 'discover');
      expect(plan.songs, hasLength(6));
      expect(plan.reasons(plan.songs.first.id), isNotEmpty);
      expect(player.order.songs.map((t) => t.id), beforeQueue);
      expect(player.playing, isTrue);
      final afterPreview = await api.profile();
      expect(afterPreview.history, beforeDj.history);
      expect(afterPreview.resume, beforeDj.resume);
      await player.startDj('focus', songs, discovery: 'discover', preview: plan);
      expect(player.order.songs.map((t) => t.id), plan.songs.map((t) => t.id));
      expect(player.djReason(plan.songs.first.id), plan.reasons(plan.songs.first.id));
      await player.detach();
      // The exact existing server emits unknown-length chunked MP3 with EQ.
      // Android now opens a fully materialized, seekable private temp file
      // rather than passing this pipe to the native StreamAudioSource proxy.
      final finiteOut = TestOutput();
      final finitePlayer = YamPlayer(finiteOut, finiteConvertedPlayback: true);
      addTearDown(() { finitePlayer.dispose(); finiteOut.dispose(); });
      final listener = await api.profile();
      expect(listener.eq.enabled, isTrue);
      finitePlayer.attach(api, restored, listener, songs);
      await finitePlayer.start([first, picks[1]]);
      expect(finitePlayer.converted, isTrue);
      expect(finiteOut.source, isA<UriAudioSource>());
      final temporaryMp3 = File.fromUri((finiteOut.source as UriAudioSource).uri);
      expect(temporaryMp3.path, isNot(songFile.path));
      final probe = await Process.run('ffprobe', [
        '-v', 'error', '-show_entries', 'format=duration',
        '-of', 'default=noprint_wrappers=1:nokey=1', temporaryMp3.path,
      ]);
      expect(probe.exitCode, 0);
      expect(double.parse((probe.stdout as String).trim()),
        closeTo(first.duration.inMilliseconds / 1000, .3));
      await finitePlayer.seek(first.duration - const Duration(seconds: 1));
      expect((finiteOut.source as UriAudioSource).uri, temporaryMp3.uri);
      expect(finitePlayer.position, first.duration - const Duration(seconds: 1));
      finiteOut.complete();
      for (int i = 0; i < 500 && (finitePlayer.busy || finitePlayer.current?.id == first.id); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(finitePlayer.current?.id, picks[1].id);
      expect(finitePlayer.playing, isTrue);
      expect(await temporaryMp3.exists(), isFalse);
      expect((await api.profile()).eq.enabled, isTrue);
      await finitePlayer.detach();
      await restored.clear();
      expect(await songFile.exists(), isFalse);
      await api.send('logout');
      await expectLater(
        api.profile(),
        throwsA(isA<Failure>().having((e) => e.status, 'status', 401)),
      );
    },
    skip: base.isEmpty
        ? 'Run python -m tests.mobile for server integration.'
        : false,
  );
}
