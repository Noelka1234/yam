import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yam/data/client.dart';
import 'package:yam/playback/output.dart';
import 'package:yam/data/models.dart';

void main() {
  test('Audio source validates exact byte ranges, lengths, and version without mislabeling payloads', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = YamClient(Uri.parse('http://127.0.0.1:${server.port}'), session: 'diagnostic');
    addTearDown(() async { client.close(); await server.close(force: true); });
    var mode = 'valid';
    final data = List.generate(32, (i) => i); // diagnostic bytes, no music
    server.listen((request) async {
      final range = request.headers.value(HttpHeaders.rangeHeader);
      expect(request.headers.value(HttpHeaders.acceptEncodingHeader), 'identity');
      final r = request.response;
      r.headers.contentType = ContentType('audio', 'wav');
      r.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      r.headers.set(HttpHeaders.etagHeader, mode == 'changed' ? '"new"' : '"old"');
      if (range == null || mode == 'ignored') {
        r.contentLength = data.length;
        r.add(data);
      } else {
        expect(range, 'bytes=4-7');
        final start = mode == 'wrong-offset' ? 0 : 4;
        final stop = start + 3;
        final total = mode == 'wrong-total' ? 64 : 32;
        r.statusCode = HttpStatus.partialContent;
        r.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$stop/$total');
        r.contentLength = mode == 'wrong-length' ? 2 : 4;
        r.add(data.sublist(start, start + r.contentLength));
      }
      await r.close();
    });
    final messages = <String>[];
    YamSource source() => YamSource(client, 1, convert: false, eq: false,
      offset: Duration.zero, onTransportFailure: (_, reason) => messages.add(reason));
    final valid = source();
    final whole = await valid.request();
    expect(whole.sourceLength, isNull);
    expect(whole.offset, isNull);
    expect((await whole.stream.toList()).expand((x) => x), data);
    final partial = await valid.request(4, 8);
    expect(partial.sourceLength, 32);
    expect(partial.offset, 4);
    expect(partial.contentLength, 4);
    expect((await partial.stream.toList()).expand((x) => x), [4,5,6,7]);
    for (final failure in ['ignored', 'wrong-offset', 'wrong-length', 'wrong-total', 'changed']) {
      mode = failure;
      await expectLater(valid.request(4, 8), throwsA(isA<Failure>()), reason: failure);
    }
    expect(messages, hasLength(1)); // duplicate extractor failures cannot trigger repeated recovery
    valid.invalidateReads();
    mode = 'wrong-offset';
    await expectLater(valid.request(4, 8), throwsA(isA<Failure>()));
    expect(messages, hasLength(2));
  });

  test('Truncated response body is surfaced once; stale explicit-seek reads do not trigger recovery', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = YamClient(Uri.parse('http://127.0.0.1:${server.port}'));
    addTearDown(() async { client.close(); await server.close(force: true); });
    server.listen((request) async {
      final socket = await request.response.detachSocket(writeHeaders: false);
      socket.write('HTTP/1.1 206 Partial Content\r\n'
        'Content-Type: audio/wav\r\nContent-Range: bytes 0-7/32\r\n'
        'Content-Length: 8\r\nConnection: close\r\n\r\n');
      socket.add([0,1,2]); // premature EOF with a valid-looking header
      await socket.flush();
      await socket.close();
    });
    var failures = 0;
    final source = YamSource(client, 1, convert: false, eq: false,
      offset: Duration.zero, onTransportFailure: (_, reason) => failures++);
    final first = await source.request(0, 8);
    await expectLater(first.stream.toList(), throwsA(anything));
    expect(failures, 1);
    final stale = await source.request(0, 8);
    source.invalidateReads(); // user explicitly seeks while an old body is pending
    await expectLater(stale.stream.toList(), throwsA(anything));
    expect(failures, 1);
    final active = await source.request(0, 8);
    await expectLater(active.stream.toList(), throwsA(anything));
    expect(failures, 2);
  });
}
