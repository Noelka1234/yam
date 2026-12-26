// Isolate the pinned just_audio byte-range API here. The stream contract is
// covered by the authenticated server integration test.
// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:io';

import 'package:just_audio/just_audio.dart';

import '../data/client.dart';
import '../data/models.dart';

/// The native player receives a local source ID. Only this Dart client handles
/// the session cookie. Byte ranges use an exclusive end here and inclusive HTTP.
class YamSource extends StreamAudioSource {
  YamSource(
    this.client,
    this.id, {
    required this.convert,
    required this.eq,
    required this.offset,
  });
  final YamClient client;
  final int id;
  final bool convert, eq;
  final Duration offset;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final r = await client.stream(
      id,
      start: start,
      end: end,
      mp3: convert,
      eq: eq,
      offset: offset,
    );
    final type = r.headers.contentType;
    final range = r.headers.value(HttpHeaders.contentRangeHeader);
    final partial = r.statusCode == 206;
    final length = r.contentLength;
    final total = range == null ? null : int.tryParse(range.split('/').last);
    if (type?.primaryType != 'audio' ||
        partial && (length < 0 || total == null)) {
      await r.drain<void>();
      throw const Failure('Unexpected audio response.');
    }
    return StreamAudioResponse(
      sourceLength: total,
      offset: partial ? start : null,
      contentLength: length < 0 ? null : length,
      stream: r.timeout(const Duration(seconds: 35)),
      contentType: type!.mimeType,
      rangeRequestsSupported:
          !convert &&
          r.headers.value(HttpHeaders.acceptRangesHeader) == 'bytes',
    );
  }
}

bool requiresMP3(Song song) =>
    Platform.isIOS && ['ogg', 'opus'].contains(song.format);

abstract interface class Output {
  bool get playing;
  Duration get position;
  ProcessingState get state;
  Stream<void> get changes;
  Stream<void> get errors;
  Stream<Duration> get positions;
  Future<void> open(AudioSource source, Duration position);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> stop();
}

class NativeOutput implements Output {
  final _player = AudioPlayer();
  @override
  bool get playing => _player.playing;
  @override
  Duration get position => _player.position;
  @override
  ProcessingState get state => _player.processingState;
  @override
  Stream<void> get changes => _player.playerStateStream;
  @override
  Stream<void> get errors => _player.errorStream;
  @override
  Stream<Duration> get positions => _player.positionStream;
  @override
  Future<void> open(AudioSource source, Duration position) async {
    await _player.setAudioSource(source, initialPosition: position);
  }

  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> seek(Duration position) => _player.seek(position);
  @override
  Future<void> stop() => _player.stop();
}
