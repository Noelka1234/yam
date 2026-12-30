import 'package:flutter_test/flutter_test.dart';
import 'package:yam/data/models.dart';

void main() {
  test('Mix accepts optional verified context and old server responses', () {
    final old = Mix.fromJson({'title': 'Daily mix 01', 'tracks': [7]});
    expect(old.tracks, [7]);
    expect(old.description, isNull);
    expect(old.reasons, isEmpty);
    final mix = Mix.fromJson({
      'title': 'Daily mix 01', 'tracks': [7],
      'description': 'Grouped by measured sound.', 'duration': 185.5,
      'artists': ['The Lakes'], 'genres': ['Rock'],
      'reasons': {'7': ['This track matched your imported Spotify taste.']},
    });
    expect(mix.duration, const Duration(milliseconds: 185500));
    expect(mix.artists, ['The Lakes']);
    expect(mix.genres, ['Rock']);
    expect(mix.reasons[7]?.single, contains('imported Spotify'));
  });
}
