import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:yam/data/client.dart';
import 'package:yam/data/device.dart';
import 'package:yam/data/library.dart';
import 'package:yam/data/models.dart';
import 'package:yam/playback/player.dart';
import 'helpers.dart';

void main() {
  test('Waveforms use the authenticated local server, cache once and never fetch offline', () async {
    const key = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.withData({});
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final api = YamClient(Uri.parse('http://127.0.0.1:${server.port}'), session: 'diagnostic', profileKey: key);
    final output = TestOutput();
    final player = YamPlayer(output);
    final library = Library(DeviceStore(), player)
      ..api = api
      ..profile = Profile.fromJson({'name': 'Alex', 'profileKey': key});
    var requests = 0;
    server.listen((request) async {
      requests++;
      expect(request.uri.path, '/api/waveform/1');
      expect(request.uri.queryParameters['edge'], 'outro');
      expect(request.cookies.single.value, 'diagnostic');
      expect(request.headers.value('X-Yam-Profile'), key);
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'edge': 'outro', 'duration': 12, 'peaks': [.3, .7]}));
      await request.response.close();
    });
    addTearDown(() async {
      library.dispose(); player.dispose(); output.dispose();
      await server.close(force: true);
    });
    final result = await (library.waveform(tone(1), 'outro', key));
    expect(result?.peaks, [.3, .7]);
    expect(await library.waveform(tone(1), 'outro', key), same(result));
    library.offline = true;
    expect(await library.waveform(tone(1), 'outro', key), same(result));
    expect(await library.waveform(tone(2), 'intro', key), isNull);
    expect(await library.waveform(tone(1), 'outro', 'b'*32), isNull);
    expect(requests, 1);
  });

}
