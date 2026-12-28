import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:yam/data/client.dart';
import 'package:yam/data/device.dart';
import 'package:yam/data/models.dart';
import 'package:yam/playback/player.dart';
import 'package:yam/playback/output.dart';
import 'package:yam/data/transitions.dart';

import 'helpers.dart';

const profileKey = 'c1111111111111111111111111111111';
Song diagnostic(int id) => Song.fromJson({...tone(id).toJson(), 'duration': 3});

Future<void> settle() async {
  for (int i = 0; i < 30; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _ConvertedDeck extends TestGaplessOutput implements FadeDeck {
  @override
  Duration? duration = const Duration(seconds: 30);
  double level = 1;
  @override
  Future<void> gain(double volume) async { level = volume; }
  void at(double value) {
    position = Duration(milliseconds: (value * 1000).round());
    updates.add(null);
  }
  @override
  Future<void> close() async => dispose();
}

class _LocalEqTestOutput extends TestGaplessOutput implements LocalEqOutput {
  _LocalEqTestOutput(this.supported);
  final bool supported;
  CurveSettings? requested;
  @override
  Future<bool> configureLocalEq(CurveSettings? curve) async {
    requested = curve;
    return supported && (curve?.enabled ?? false);
  }
}

class _Fixture {
  late Directory folder;
  late HttpServer server;
  late YamClient client;
  late DeviceFiles files;
  late final output = _LocalEqTestOutput(localEq);
  final decks = <_ConvertedDeck>[];
  late final DeckMixer mixer = DeckMixer(() { final deck = _ConvertedDeck(); decks.add(deck); return deck; }, enableSmart: true);
  late final player = YamPlayer(smartOutput ? mixer : output, finiteConvertedPlayback: true);
  final bool smartOutput, localEq;
  final profile = Profile.fromJson({'name': 'Conversion diagnostic', 'profileKey': profileKey,
    'eq': {'enabled': true, 'bands': List.filled(10, 0)}});
  late final List<Song> songs;
  _Fixture({bool long = false, this.smartOutput = false, this.localEq = false}) {
    songs = [for (var id = 1; id <= 2; id++) Song.fromJson({...diagnostic(id).toJson(), "duration": long ? 30 : 3})];
  }
  late Uint8List bytes;
  final requests = <Uri>[];
  final events = <(String, Json)>[];
  Completer<void>? hold, firstChunk;
  bool blockFirst = false, blockSecond = false;

  Future<void> start() async {
    folder = await Directory.systemTemp.createTemp('yam-conversion-test-');
    // Only a synthetic diagnostic tone, generated locally. A piped 192k
    // MP3 deliberately has no finite Xing header (as in the old server).
    final generated = await Process.run('ffmpeg', [
      '-nostdin', '-v', 'error', '-f', 'lavfi', '-i', 'sine=frequency=431:duration=3',
      '-c:a', 'libmp3lame', '-b:a', '192k', '-f', 'mp3', 'pipe:1',
    ], stdoutEncoding: null);
    expect(generated.exitCode, 0);
    bytes = Uint8List.fromList(generated.stdout as List<int>);
    expect(bytes.length, greaterThan(10000));
    files = DeviceFiles(folder, profileKey);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    client = YamClient(Uri.parse('http://127.0.0.1:${server.port}'),
      profileKey: profileKey, session: 'diagnostic');
    server.listen((request) async {
      final r = request.response;
      try {
        expect(request.headers.value('X-Yam-Profile'), profileKey);
        expect(request.cookies.single.value, 'diagnostic');
        if (request.uri.path.startsWith('/api/stream/')) {
          requests.add(request.uri);
          expect(request.uri.queryParameters['format'], 'mp3');
          expect(double.parse(request.uri.queryParameters['start']!), 0);
          expect(request.uri.queryParameters['eq'], '1');
          expect(request.headers.value(HttpHeaders.rangeHeader), isNull);
          expect(request.headers.value(HttpHeaders.acceptEncodingHeader), 'identity');
          r.headers.contentType = ContentType('audio', 'mpeg');
          r.bufferOutput = false; // unknown-length chunked response
          if (((blockFirst && request.uri.path.endsWith('/1')) || (blockSecond && request.uri.path.endsWith('/2')))) {
            r.add(bytes.sublist(0, 1024));
            await r.flush();
            firstChunk?.complete();
            await hold?.future;
          }
          // Small chunks exercise write backpressure and true EOF.
          for (int at = ((blockFirst && request.uri.path.endsWith('/1')) || (blockSecond && request.uri.path.endsWith('/2'))) ? 1024 : 0;
              at < bytes.length; at += 1000) {
            r.add(bytes.sublist(at, (at + 1000).clamp(0, bytes.length)));
            await r.flush();
          }
        } else {
          final text = await utf8.decoder.bind(request).join();
          final payload = text.isEmpty ? <String, dynamic>{} : jsonDecode(text) as Json;
          events.add((request.uri.path, payload));
          r.headers.contentType = ContentType.json;
          r.write(jsonEncode({'play': 1, 'revision': 'diagnostic'}));
        }
        await r.close();
      } catch (_) {
        // Cancellation deliberately disconnects a blocked conversion.
        try { await r.close(); } catch (_) {}
      }
    });
    player.attach(client, files, profile, Catalogue(songs));
  }

  Future<void> close() async {
    if (hold != null && !hold!.isCompleted) hold!.complete();
    await player.detach();
    if (smartOutput) await mixer.close();
    player.dispose();
    output.dispose();
    client.close();
    await server.close(force: true);
    await folder.delete(recursive: true);
  }

  File loadedFile() {
    expect(output.source, isA<UriAudioSource>());
    final source = output.source! as UriAudioSource;
    expect(source.uri.scheme, 'file');
    return File.fromUri(source.uri);
  }
}

void main() {
  test('native EQ selects instant original stream instead of finite conversion', () async {
    final f = _Fixture(localEq: true);
    await f.start();
    addTearDown(f.close);
    await f.player.start(f.songs);
    expect(f.output.requested?.enabled, true);
    expect(f.output.source, isA<YamSource>());
    final source = f.output.source as YamSource;
    expect(source.convert, false);
    expect(source.eq, false);
    expect(f.requests, isEmpty);
    expect(f.player.preparingConversion, false);
    expect(f.player.converted, false);
  });

  test('seek and native EOF reuse the same in-flight successor without a second request', () async {
    final f = _Fixture(long: true);
    await f.start();
    addTearDown(f.close);
    f.blockSecond = true;
    f.hold = Completer<void>();
    f.firstChunk = Completer<void>();
    await f.player.start(f.songs);
    await f.firstChunk!.future.timeout(const Duration(seconds: 5));
    await f.player.seek(const Duration(seconds: 29));
    expect(f.player.current!.id, 1);
    f.output.complete();
    await settle();
    expect(f.requests, hasLength(2));
    f.hold!.complete();
    for (int i = 0; i < 100 && (f.player.current?.id == 1 || f.player.busy); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(f.player.current!.id, 2);
    expect(f.player.playing, isTrue);
    expect(f.requests, hasLength(2));
    expect(f.player.converted, isTrue);
  });

  test('skip completes without waiting for the following prefetch', () async {
    final f = _Fixture(long: true);
    await f.start();
    addTearDown(f.close);
    f.blockSecond = true;
    final second = f.hold = Completer<void>();
    f.firstChunk = Completer<void>();
    await f.player.start([...f.songs, f.songs.first]);
    await f.firstChunk!.future.timeout(const Duration(seconds: 5));
    final skip = f.player.skipToNext();
    f.blockFirst = true;
    f.firstChunk = Completer<void>();
    f.hold = Completer<void>();
    second.complete();
    await f.firstChunk!.future.timeout(const Duration(seconds: 5));
    await skip.timeout(const Duration(seconds: 2));
    expect(f.player.current!.id, 2);
    expect(f.player.playing, isTrue);
    expect(f.requests, hasLength(3));
    f.hold!.complete();
    await settle();
  });

  test('converted local next file arms actual pair Custom mix and retires outgoing only at EOF', () async {
    final f = _Fixture(long: true, smartOutput: true);
    await f.start();
    addTearDown(f.close);
    await f.player.start(f.songs);
    for (int i = 0; i < 100 && f.requests.length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await settle();
    f.player.applyPolicy(null,
      const TransitionPolicy(TransitionPreset.custom, Duration(seconds: 4)));
    await settle();
    final out = f.decks.first;
    final first = File.fromUri((out.source as UriAudioSource).uri);
    out.at(20);
    await settle();
    expect(f.decks, hasLength(2));
    final into = f.decks.last;
    final second = File.fromUri((into.source as UriAudioSource).uri);
    expect(await second.exists(), isTrue);
    expect(into.playing, isFalse);
    out.at(26);
    await settle();
    expect(into.playing, isTrue);
    into.at(1);
    out.at(27);
    await settle();
    expect(f.player.current!.id, 1);
    expect(await first.exists(), isTrue);
    into.at(4);
    out.complete();
    await settle();
    expect(f.player.current!.id, 2);
    expect(f.player.position, const Duration(seconds: 4));
    expect(f.player.converted, isTrue);
    expect(await first.exists(), isFalse);
    expect(await second.exists(), isTrue);
    expect(f.requests, hasLength(2));
    await f.player.stop();
    expect(await second.exists(), isFalse);
  });

  test('finite successor is prepared once and reused by direct native EOF', () async {
    final f = _Fixture(long: true);
    await f.start();
    addTearDown(f.close);
    await f.player.start(f.songs);
    for (int i = 0; i < 100 && f.requests.length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await settle();
    expect(f.requests, hasLength(2));
    expect(f.output.nextSource, isNull);
    final first = f.loadedFile();
    final cache = Directory('${f.files.folder.path}/playback-conversion');
    expect(await cache.list().length, 2);
    f.output.complete();
    await settle();
    expect(f.player.current!.id, 2);
    expect(f.requests, hasLength(2));
    expect(await first.exists(), isFalse);
    expect(await cache.list().length, 1);
    await f.player.stop();
    expect(await cache.list().length, 0);
  });

  test('held next conversion is cancelled when removed from the queue', () async {
    final f = _Fixture(long: true);
    await f.start();
    addTearDown(f.close);
    f.blockSecond = true;
    f.hold = Completer<void>();
    f.firstChunk = Completer<void>();
    await f.player.start(f.songs);
    await f.firstChunk!.future.timeout(const Duration(seconds: 5));
    await f.player.remove(1);
    await settle();
    final cache = Directory('${f.files.folder.path}/playback-conversion');
    expect(await cache.list().length, 1);
    expect(f.player.current!.id, 1);
    expect(f.player.playing, isTrue);
    await f.player.stop();
    expect(await cache.list().length, 0);
  });

  test('Android converted EQ uses finite authentic MP3 file, local seek and native EOF advance', () async {
    final f = _Fixture();
    await f.start();
    addTearDown(f.close);
    await f.player.start(f.songs);
    await settle();
    expect(f.player.converted, isTrue);
    expect(f.player.current!.id, 1);
    expect(f.player.playing, isTrue);
    final first = f.loadedFile();
    expect(await first.readAsBytes(), f.bytes);
    expect(f.requests, hasLength(1));
    expect(f.files.saved, isEmpty);
    // A same-profile reconnect/cache refresh must not reap the active file,
    // even if it constructs another DeviceFiles instance.
    await f.files.load();
    final reconnect = DeviceFiles(f.folder, profileKey);
    await reconnect.load();
    expect(await first.exists(), isTrue);
    // FFprobe obtains a finite duration from the materialized CBR recording
    // despite the original HTTP conversion having unknown length.
    final duration = await Process.run('ffprobe', [
      '-v','error','-show_entries','format=duration','-of','default=noprint_wrappers=1:nokey=1',first.path,
    ]);
    expect(duration.exitCode, 0);
    expect(double.parse((duration.stdout as String).trim()), closeTo(3, .15));
    final decoded = await Process.run('ffmpeg', ['-nostdin','-v','error','-i',first.path,'-f','null','-']);
    expect(decoded.exitCode, 0);
    await f.player.seek(const Duration(milliseconds: 2700));
    await settle();
    expect(f.player.position, const Duration(milliseconds: 2700));
    expect(f.loadedFile().path, first.path);
    expect(f.requests, hasLength(1)); // no server re-conversion on seek
    f.output.complete();
    await settle();
    // Complete fixture transfer may take longer on a loaded CI machine.
    for (int i = 0; i < 100 && f.player.busy; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(f.player.current!.id, 2);
    expect(f.player.playing, isTrue);
    expect(f.player.position, Duration.zero);
    final second = f.loadedFile();
    expect(second.path, isNot(first.path));
    expect(await first.exists(), isFalse);
    expect(f.events.where((e) => e.$2['outcome'] == 'finish'), hasLength(1));
    expect(f.requests, hasLength(2));
    await f.player.stop();
    expect(await second.exists(), isFalse);
    expect(f.files.saved, isEmpty);
    expect(f.profile.eq.enabled, isTrue);
  });

  test('A seek while conversion is preparing opens the same finite file at the updated position', () async {
    final f = _Fixture();
    await f.start();
    addTearDown(f.close);
    f.blockFirst = true;
    f.hold = Completer<void>();
    f.firstChunk = Completer<void>();
    final initial = f.player.start(f.songs);
    await f.firstChunk!.future.timeout(const Duration(seconds: 5));
    expect(f.player.preparingConversion, isTrue);
    await f.player.seek(const Duration(milliseconds: 1800));
    // A concurrent same-profile cache scan must leave the staging transfer intact.
    await DeviceFiles(f.folder, profileKey).load();
    f.hold!.complete();
    await initial.timeout(const Duration(seconds: 5));
    await settle();
    expect(f.player.current!.id, 1);
    expect(f.player.position, const Duration(milliseconds: 1800));
    expect(await f.loadedFile().readAsBytes(), f.bytes);
    expect(f.requests, hasLength(1));
  });

  test('Skip cancels a held conversion; seek during loading changes file position without issuing another transfer', () async {
    final f = _Fixture();
    await f.start();
    addTearDown(f.close);
    f.blockFirst = true;
    f.hold = Completer<void>();
    f.firstChunk = Completer<void>();
    final initial = f.player.start(f.songs);
    await f.firstChunk!.future.timeout(const Duration(seconds: 5));
    expect(f.player.preparingConversion, isTrue);
    final seek = f.player.seek(const Duration(milliseconds: 1800));
    await seek;
    expect(f.player.position, const Duration(milliseconds: 1800));
    expect(f.requests, hasLength(1));
    await f.player.skipToNext().timeout(const Duration(seconds: 5));
    await initial.timeout(const Duration(seconds: 5));
    await settle();
    expect(f.player.current!.id, 2);
    expect(f.loadedFile().existsSync(), isTrue);
    expect(f.requests.map((r) => r.path), ['/api/stream/1','/api/stream/2']);
    final temporary = Directory('${f.files.folder.path}/playback-conversion');
    expect(await temporary.list().length, 1); // only active temp, cancelled one removed
    await f.player.stop();
    expect(await temporary.list().length, 0);
  });

  test('Temporary conversion rejects limits and reaps interrupted files without publishing offline entries', () async {
    final f = _Fixture();
    await f.start();
    addTearDown(f.close);
    await expectLater(f.files.convertForPlayback(f.client, f.songs.first, eq: true,
      cancellation: MediaCancellation(), maxBytes: 1024), throwsA(isA<Failure>()));
    final temporary = Directory('${f.files.folder.path}/playback-conversion');
    expect(await temporary.list().length, 0);
    f.blockFirst = true;
    f.hold = Completer<void>();
    f.firstChunk = Completer<void>();
    final pending = f.files.convertForPlayback(f.client, f.songs.first, eq: true,
      cancellation: MediaCancellation(), timeout: const Duration(milliseconds: 300));
    await expectLater(pending, throwsA(isA<Failure>()));
    expect(await temporary.list().length, 0);
    final stale = Directory('${temporary.path}/run-crash');
    await stale.create(recursive: true);
    await File('${stale.path}/audio.part').writeAsBytes([0,1,2]);
    await f.files.load();
    expect(await stale.exists(), isFalse);
    expect(f.files.saved, isEmpty);
  });
}
