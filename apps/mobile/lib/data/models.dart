typedef Json = Map<String, dynamic>;

List<int> ids(dynamic list) => List<int>.from(list as List? ?? const []);

String clock(Duration value) {
  final seconds = value.inSeconds.clamp(0, 99999999);
  final s = (seconds % 60).toString().padLeft(2, '0');
  return '${seconds ~/ 60}:$s';
}

Duration seconds(num value) => Duration(milliseconds: (value * 1000).round());

class Song {
  Song.fromJson(Json json)
    : id = json['id'],
      title = json['title'],
      artist = json['artist'],
      artistNames = List<String>.from(json['artist_names'] as List? ?? [json['artist']]),
      artistPortraits = Map<String, String>.from(json['artist_portraits'] as Map? ?? const {}),
      artistPortraitCredits = (json['artist_portrait_credits'] as Map? ?? const {}).map<String, Map<String, String>>((name, credit) => MapEntry(name as String, Map<String, String>.from(credit as Map))),
      album = json['album'],
      albumArtist = json['album_artist'] ?? json['artist'],
      albumId = json['album_id'],
      albumTitle = json['album_title'] ?? json['album'],
      albumDisplayArtist = json['album_display_artist'] ?? json['album_artist'] ?? json['artist'],
      format = json['format'],
      duration = seconds(json['duration']),
      disc = json['disc_number'] ?? 0,
      number = json['track_number'] ?? 0,
      year = json['year']?.toString(),
      genre = json['genre'],
      art = json['art'],
      tempo = (json['bpm'] as num?)?.toDouble(),
      key = json['musical_key'],
      energy = (json['energy'] as num?)?.toDouble(),
      pulse = (json['pulse'] as num?)?.toDouble(),
      loudnessDb = (json['loudness_db'] as num?)?.toDouble(),
      analysisFailed = json['analysis_failed'] == 1 || json['analysis_failed'] == true;

  final int id, disc, number;
  final Duration duration;
  final String title, artist, album, albumArtist, format;
  final List<String> artistNames;
  final Map<String, String> artistPortraits;
  final Map<String, Map<String, String>> artistPortraitCredits;
  List<String> get browseArtists => artistNames.isEmpty ? [artist] : artistNames;
  final String? genre, year, art, key, albumId;
  final String albumTitle, albumDisplayArtist;
  int? get bpm => tempo?.round();
  final double? tempo, energy, pulse, loudnessDb;
  final bool analysisFailed;

  (String, String) get albumKey => albumId != null
      ? ('id', albumId!)
      : (albumArtist.trim().toLowerCase(), album.trim().toLowerCase());
  late final String search = [
    title,
    artist,
    album,
    albumArtist,
    albumTitle,
    albumDisplayArtist,
    genre,
    year,
  ].nonNulls.join(' ').toLowerCase();
  String get details => [
    format.toUpperCase(),
    year,
    genre,
    if (bpm != null) '$bpm BPM',
    key,
    if (energy != null) '${(energy! * 100).round()}% energy',
  ].nonNulls.join(' · ');

  Json toJson() => {
    'id': id,
    'title': title,
    'artist': artist,
    'artist_names': browseArtists,
    if (artistPortraits.isNotEmpty) 'artist_portraits': artistPortraits,
    if (artistPortraitCredits.isNotEmpty) 'artist_portrait_credits': artistPortraitCredits,
    'album': album,
    'album_artist': albumArtist,
    'album_id': albumId,
    'album_title': albumTitle,
    'album_display_artist': albumDisplayArtist,
    'genre': genre,
    'year': year,
    'art': art,
    'format': format,
    'duration': duration.inMilliseconds / 1000,
    'track_number': number,
    'disc_number': disc,
    'bpm': tempo,
    'musical_key': key,
    'energy': energy,
    'pulse': pulse,
    'loudness_db': loudnessDb,
    'analysis_failed': analysisFailed ? 1 : 0,
  };
}

class Mix {
  Mix.fromJson(Json json)
    : title = json['title'],
      tracks = ids(json['tracks']),
      description = json['description'] as String?,
      duration = json['duration'] is num ? seconds(json['duration']) : null,
      artists = List<String>.from(json['artists'] as List? ?? const []),
      genres = List<String>.from(json['genres'] as List? ?? const []),
      reasons = (json['reasons'] as Map? ?? const {}).map<int, List<String>>((key, value) =>
        MapEntry(int.parse(key.toString()), List<String>.from(value as List)));
  final String title;
  final List<int> tracks;
  final String? description;
  final Duration? duration;
  final List<String> artists, genres;
  final Map<int, List<String>> reasons;
}

class Playlist {
  Playlist.fromJson(Json json)
    : id = json['id'],
      name = json['name'],
      tracks = ids(json['tracks']);
  final int id;
  String name;
  List<int> tracks;
}

class CurveSettings {
  CurveSettings(this.enabled, this.bands);
  CurveSettings.fromJson(Json json)
    : enabled = json['enabled'] ?? false,
      bands = json['bands'] == null ? List.filled(10, 0) : ids(json['bands']);
  final bool enabled;
  final List<int> bands;
  Json toJson() => {'enabled': enabled, 'bands': bands};
}

class Profile {
  Profile.fromJson(Json json)
    : key = json['profileKey'],
      name = json['name'],
      admin = json['admin'] == 1,
      theme = json['theme'] ?? 'glass',
      likes = ids(json['likes']).toSet(),
      history = [
        for (final entry in (json['history'] ?? [])) entry['track'] as int,
      ],
      lists = [
        for (final entry in (json['playlists'] ?? [])) Playlist.fromJson(entry),
      ],
      eq = CurveSettings.fromJson(json['eq'] ?? {}),
      resume = json['playback'] ?? {},
      revision = json['playbackRevision'];

  final String key, name;
  final bool admin;
  String theme;
  CurveSettings eq;
  final Set<int> likes;
  final List<int> history;
  final List<Playlist> lists;
  final Json resume;
  final String? revision;
}

class Catalogue {
  Catalogue(Iterable<Song> items) {
    for (final song in items) {
      songs[song.id] = song;
      albums.putIfAbsent(song.albumKey, () => []).add(song);
      for (final name in song.browseArtists.toSet()) {
        artists.putIfAbsent(name, () => []).add(song);
        final portrait = song.artistPortraits[name];
        if (portrait != null && RegExp(r'^[a-f0-9]{64}\.(jpg|png|webp)$').hasMatch(portrait)) {
          artistPortraits.putIfAbsent(name, () => portrait);
          final credit = song.artistPortraitCredits[name];
          if (credit != null && artistPortraits[name] == portrait) {
            artistPortraitCredits.putIfAbsent(name, () => credit);
          }
        }
      }
    }
    for (final album in albums.values) {
      album.sort((a, b) {
        final disc = a.disc.compareTo(b.disc);
        if (disc != 0) return disc;
        return a.number.compareTo(b.number);
      });
    }
  }

  final songs = <int, Song>{};
  final albums = <(String, String), List<Song>>{};
  final artists = <String, List<Song>>{};
  final artistPortraits = <String, String>{};
  final artistPortraitCredits = <String, Map<String, String>>{};

  List<Song> resolve(Iterable<int> ids) =>
      ids.map((id) => songs[id]).nonNulls.toList();
  List<Song> find(String term) {
    final parts = term.trim().toLowerCase().split(RegExp(r'\s+'));
    return songs.values.where((s) => parts.every(s.search.contains)).toList();
  }
}

class Failure implements Exception {
  const Failure(this.message, [this.status]);
  final String message;
  final int? status;
  @override
  String toString() => message;
}
