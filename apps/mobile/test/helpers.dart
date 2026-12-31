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

/// Deliberately fictional tracks and release names for artist-page checks.
List<Song> artistDetailFixture({
  String artist = 'June Ellis',
  String portrait = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.png',
  Map<String, String> credit = const {
    'title': 'Fictional fixture portrait',
    'creator': 'Fixture photographer',
    'source': 'https://example.org/photo',
    'license': 'CC-BY-4.0',
    'license_url': 'https://creativecommons.org/licenses/by/4.0/',
    'changes': 'Resized fictional artwork',
  },
}) => [
  for (var id = 0; id < 3; id++)
    Song.fromJson({
      ...tone(id).toJson(),
      'title': ['Fixture Dawn', 'Fixture Night', 'Fixture Duet'][id],
      'artist': id == 2 ? '$artist; Fixture collaborator' : artist,
      'artist_names': [artist, if (id == 2) 'Fixture collaborator'],
      'album': id == 2 ? 'Synthetic guest release' : 'Synthetic release A',
      'album_artist': id == 2 ? 'Fixture collaborator' : artist,
      'album_id': id == 2 ? 'fixture-guest' : 'fixture-release',
      'album_title': id == 2 ? 'Synthetic guest release' : 'Synthetic release A',
      'album_display_artist': id == 2 ? 'Fixture collaborator' : artist,
      'track_number': id + 1,
      'artist_portraits': {artist: portrait},
      'artist_portrait_credits': {artist: credit},
    }),
  Song.fromJson({
    ...tone(3).toJson(),
    'title': 'Unrelated fixture track',
    'artist': 'Unrelated fixture',
    'artist_names': ['Unrelated fixture'],
    'album': 'Unrelated fixture release',
    'album_artist': 'Unrelated fixture',
    'album_id': 'fixture-unrelated',
    'album_title': 'Unrelated fixture release',
    'album_display_artist': 'Unrelated fixture',
  }),
];

Json artistDetailStats(String artist) => {
  'artist': artist,
  'completedPlays': 8,
  'topTracks': [
    {'id': 1, 'plays': 5},
    {'id': 0, 'plays': 3},
    {'id': 2, 'plays': 0},
    {'id': 3, 'plays': 99},
    {'id': 999, 'plays': 11},
  ],
};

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
