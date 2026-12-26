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
