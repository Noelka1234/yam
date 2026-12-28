import 'dart:async';

import 'package:just_audio/just_audio.dart';
import 'package:yam/data/models.dart';
import 'package:yam/playback/output.dart';

Song tone(int id) => Song.fromJson({
  'id': id,
  'title': [
    'First Light',
    'Echoes',
    'Still Water',
    'Northern Trail',
    'Old Friends',
    'Sleeping City',
  ][id % 6],
  'artist': ['June Ellis', 'Marin', 'The Relays'][id % 3],
  'album': ['Tide Pools', 'Soft Focus', 'Outlines', 'Palm House'][id % 4],
  'duration': 164.4,
  'format': 'flac',
  'genre': 'Jazz',
  'year': '2024',
  'bpm': 116,
});

/// A controllable native output. The app handler, queue and API are real.
class TestOutput implements Output {
  final updates = StreamController<void>.broadcast();
  final failures = StreamController<void>.broadcast();
  @override
  bool playing = false;
  @override
  Duration position = Duration.zero;
  @override
  ProcessingState state = ProcessingState.idle;
  @override
  Stream<void> get changes => updates.stream;
  @override
  Stream<void> get errors => failures.stream;
  @override
  Stream<Duration> get positions => updates.stream.map((_) => position);
  AudioSource? source;
  @override
  Future<void> open(AudioSource source, Duration position) async {
    this.source = source;
    this.position = position;
    state = ProcessingState.ready;
    updates.add(null);
  }

  @override
  Future<void> play() async {
    playing = true;
    updates.add(null);
  }

  @override
  Future<void> pause() async {
    playing = false;
    updates.add(null);
  }

  @override
  Future<void> seek(Duration position) async {
    this.position = position;
    updates.add(null);
  }

  @override
  Future<void> stop() async {
    playing = false;
    state = ProcessingState.idle;
    updates.add(null);
  }

  void complete() {
    state = ProcessingState.completed;
    updates.add(null);
  }

  void dispose() {
    updates.close();
    failures.close();
  }
}


/// Models a native two-item queue. Crossing the native boundary does not
/// invoke open(), pause() or play() a second time.
class TestGaplessOutput extends TestOutput implements GaplessOutput {
  @override
  bool get supportsGapless => true;
  @override
  AudioSource? get activeSource => source;
  AudioSource? nextSource;
  int loads = 0;
  bool failPreload = false;

  @override
  Future<void> open(AudioSource source, Duration position) async {
    loads++;
    nextSource = null;
    await super.open(source, position);
  }

  @override
  Future<bool> prepareNext(AudioSource current, AudioSource? next) async {
    if (source != current) return false;
    if (next != null && failPreload) throw StateError('Cannot preload');
    nextSource = next;
    return true;
  }

  void nativeAdvance() {
    if (nextSource == null) {
      complete();
      return;
    }
    source = nextSource;
    nextSource = null;
    position = Duration.zero;
    updates.add(null);
  }
}
