import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yam/data/client.dart';
import 'package:yam/playback/output.dart';
import 'package:just_audio/just_audio.dart';

void main() {
  late Directory cache;
  late HttpServer server;
  late YamClient client;
  late List<int> data;
  late String mode;
  late List<String?> ranges;
  late int failures;
  late Completer<void> started;
  setUp(() async {
    cache = await Directory.systemTemp.createTemp('yam-pcm-test-');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    client = YamClient(Uri.parse('http://127.0.0.1:${server.port}'), session: 'diagnostic');
    data = List.generate(32, (i) => i);
    mode = 'valid';
    ranges = [];
    failures = 0;
    started = Completer<void>();
    server.listen((request) async {
      final range = request.headers.value(HttpHeaders.rangeHeader);
      ranges.add(range);
      expect(request.cookies.single.value, 'diagnostic');
      expect(request.headers.value(HttpHeaders.acceptEncodingHeader), 'identity');
      final r = request.response;
      try {
        final tag = mode == 'changed' ? 'new' : 'old';
        if (mode == 'truncated') {
          final socket = await r.detachSocket(writeHeaders: false);
          socket.write('HTTP/1.1 206 Partial Content\r\nContent-Type: audio/wav\r\n'
              'Content-Range: bytes 0-31/32\r\nContent-Length: 32\r\nConnection: close\r\n\r\n');
          socket.add(data.take(4).toList());
          await socket.flush();
          await socket.close();
          return;
        }
        r.headers.contentType = ContentType('audio', 'wav');
        if (mode != 'missing-validator') r.headers.set(HttpHeaders.etagHeader, tag);
        r.contentLength = data.length;
        if (mode != 'ignored') {
          r.statusCode = 206;
          r.headers.set(HttpHeaders.contentRangeHeader, 'bytes 0-31/32');
        }
        if (mode == 'stall') {
          r.bufferOutput = false;
          r.add(data.take(4).toList());
          await r.flush();
          started.complete();
          await Future<void>.delayed(const Duration(milliseconds: 300));
          r.add(data.skip(4).toList());
        } else {
          r.add(data);
        }
        await r.close();
      } catch (_) { /* Cancelled optional request. */ }
    });
  });
  tearDown(() async {
    client.close();
    await server.close(force: true);
    await cache.delete(recursive: true);
  });
  YamSource source({bool convert = false, bool eq = false}) => YamSource(client, 1,
      convert: convert, eq: eq, offset: Duration.zero,
      onTransportFailure: (_,_) => failures++);
  Future<bool> empty() async => !(await cache.list(recursive: true).toList()).any((e) => e is File);

  test('private complete originals use authenticated range and shared byte budget', () async {
    final stager = PcmSourceStager(cache: cache, maxBytes: 40);
    try {
      final first = await stager.stage(source());
      expect(await File(first.source.uri.toFilePath()).readAsBytes(), data);
      expect(first.matchesCurrent, isTrue);
      expect(ranges, ['bytes=0-']);
      await expectLater(stager.stage(source()), throwsA(isA<Object>()));
      // Failed successor staging does not remove a still-leased first recording.
      expect(await File(first.source.uri.toFilePath()).exists(), isTrue);
      await first.release();
      expect(await empty(), isTrue);
      expect(failures, 0);
    } finally { stager.finish(); }
  });

  test('optional invalid range or version does not recover the active stream', () async {
    final active = source();
    await (await active.request(0)).stream.drain<void>();
    for (final invalid in ['ignored', 'changed', 'missing-validator', 'truncated']) {
      mode = invalid;
      final stager = PcmSourceStager(cache: cache);
      try {
        await expectLater(stager.stage(active), throwsA(isA<Object>()));
        expect(await empty(), isTrue);
        expect(failures, 0);
      } finally { stager.finish(); }
    }
  });

  test('cancellation and deadline remove partial files', () async {
    mode = 'stall';
    for (final manual in [true, false]) {
      started = Completer<void>();
      final stager = PcmSourceStager(cache: cache, timeout: const Duration(milliseconds: 100));
      try {
        final future = expectLater(stager.stage(source()), throwsA(isA<Object>()));
        await started.future;
        if (manual) stager.cancel();
        await future;
        expect(await empty(), isTrue);
        expect(failures, 0);
      } finally { stager.finish(); }
    }
  });

  test('borrowed finite file remains untouched and converted streams are not staged', () async {
    final file = File('${cache.path}/download')..writeAsBytesSync(data);
    final stager = PcmSourceStager(cache: cache);
    try {
      final staged = await stager.stage(AudioSource.file(file.path));
      await staged.release();
      expect(await file.readAsBytes(), data);
      await expectLater(stager.stage(source(convert: true)), throwsA(isA<Object>()));
      await expectLater(stager.stage(source(eq: true)), throwsA(isA<Object>()));
      expect(ranges, isEmpty);
    } finally { stager.finish(); }
  });
}
