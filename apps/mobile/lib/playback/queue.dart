import 'dart:math';

import '../data/models.dart';

enum Repeat { off, all, one }

/// Shuffle is a permutation of positions, not IDs. Two copies of a song can
/// occupy different queue positions and Previous reverses the traversal.
class PlayOrder {
  PlayOrder({Random? random}) : _random = random ?? Random();
  final Random _random;
  final songs = <Song>[];
  int index = 0, generation = 0;
  List<int>? _order;
  Repeat repeat = Repeat.off;
  bool get shuffled => _order != null;
  Song? get current => songs.isEmpty ? null : songs[index];
  // Freeze the actual traversal (including duplicates) rather than reshuffling
  // on the receiving device. The recipient plays this order linearly.
  List<int> get handoffOrder =>
      List.of(_order ?? List.generate(songs.length, (i) => i));


  void setShuffle(bool value) {
    if (!value) {
      _order = null;
      return;
    }
    final rest = List.generate(songs.length, (i) => i)
      ..remove(index)
      ..shuffle(_random);
    _order = [if (songs.isNotEmpty) index, ...rest];
  }

  void _changed() {
    generation++;
    if (shuffled) setShuffle(true);
  }

  void replace(List<Song> tracks, [int at = 0]) {
    final copy = List.of(tracks);
    songs
      ..clear()
      ..addAll(copy);
    index = songs.isEmpty ? 0 : at.clamp(0, songs.length - 1);
    _changed();
  }

  void add(Song song, {bool next = false}) {
    if (next && songs.isNotEmpty) {
      songs.insert(index + 1, song);
    } else {
      songs.add(song);
    }
    generation++;
    final order = _order;
    if (order != null) {
      final at = next && songs.length > 1 ? index + 1 : songs.length - 1;
      final cursor = order.indexOf(index);
      for (int i = 0; i < order.length; i++) {
        if (order[i] >= at) order[i]++;
      }
      order.insert(next ? cursor + 1 : order.length, at);
    }
  }

  void move(int from, int to) {
    if (from == to ||
        from < 0 ||
        to < 0 ||
        from >= songs.length ||
        to >= songs.length) {
      return;
    }
    songs.insert(to, songs.removeAt(from));
    int remap(int i) {
      if (i == from) return to;
      if (from < i && i <= to) return i - 1;
      if (to <= i && i < from) return i + 1;
      return i;
    }

    index = remap(index);
    _order = _order?.map(remap).toList();
    generation++;
  }

  void remove(int at) {
    final order = _order;
    final cursor = order?.indexOf(at);
    songs.removeAt(at);
    if (order != null) {
      order.removeAt(cursor!);
      for (int i = 0; i < order.length; i++) {
        if (order[i] > at) order[i]--;
      }
    }
    if (index == at && order != null && order.isNotEmpty) {
      index = order[min(cursor!, order.length - 1)];
    } else if (at < index || index >= songs.length) {
      index = max(0, index - 1);
    }
    generation++;
  }

  int? next({bool automatic = false, int step = 1}) {
    if (songs.isEmpty) return null;
    if (automatic && repeat == Repeat.one) return index;
    final at = _order?.indexOf(index) ?? index;
    if (automatic && repeat == Repeat.off && at == songs.length - 1) {
      return null;
    }
    final pos = (at + step) % songs.length;
    return _order?[pos] ?? pos;
  }
}
