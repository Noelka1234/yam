import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:yam/data/client.dart';
import 'package:yam/data/device.dart';
import 'package:yam/data/lyrics.dart';
import 'package:yam/data/models.dart';
import 'helpers.dart';

final fixture = {
  'synced': true,
  'lines': [
    {'time_ms': 1000, 'text': 'Diagnostic alpha'},
    {'time_ms': 3000, 'text': 'Diagnostic beta'},
    {'time_ms': 3000, 'text': 'Diagnostic repeat'},
  ],
};

class LyricsClient extends YamClient {
  LyricsClient() : super(Uri.parse('https://yam.example'));
  @override
  Future<Json> get(String path) async {
    expect(path, 'lyrics/1');
    return fixture;
  }
}

void main() {
  test('Lyrics validation and rightmost timestamp follow actual playback', () {
    final lyrics = TrackLyrics.fromJson(fixture);
    expect(lyrics.activeIndex(Duration.zero), -1);
    expect(lyrics.activeIndex(const Duration(seconds: 1)), 0);
    expect(lyrics.activeIndex(const Duration(seconds: 3)), 2);
    expect(lyrics.activeIndex(const Duration(milliseconds: 2999)), 0);
    expect(TrackLyrics.fromJson({'synced': false, 'lines': [{'text': 'Untimed'}]}).activeIndex(Duration.zero), -1);
    expect(() => TrackLyrics.fromJson({'synced': true, 'lines': [
      {'time_ms': 2000, 'text': 'A'}, {'time_ms': 1000, 'text': 'B'}
    ]}), throwsA(isA<Failure>()));
  });

  test('Downloaded lyrics are private, available without server, and removed with song', () async {
    final root = await Directory.systemTemp.createTemp('yam-native-lyrics-test');
    addTearDown(() => root.delete(recursive: true));
    final store = DeviceFiles(root, '0' * 32), song = tone(1);
    final client = LyricsClient();
    addTearDown(client.close);
    expect(await store.lyrics(client, song), isNull); // No cache for streamed-only song.
    store.saved[song.id] = song;
    expect((await store.lyrics(client, song))?.lines.last.text, 'Diagnostic repeat');
    final restarted = DeviceFiles(root, '0' * 32)..saved[song.id] = song;
    expect((await restarted.lyrics(null, song))?.activeIndex(const Duration(seconds: 3)), 2);
    final other = DeviceFiles(root, '1' * 32)..saved[song.id] = song;
    expect(await other.lyrics(null, song), isNull);
    await restarted.remove(song.id);
    expect(await restarted.lyrics(null, song), isNull);
    expect(await store.lyrics(null, song), isNull);
    await store.clear();
  });
}
