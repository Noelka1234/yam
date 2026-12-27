from apps.server.albums import album_identity


def track(id, artist='Example', title=None, album='Midnight', folder='/music/Example/Midnight', **kwargs):
    return dict(id=id, root='/music', path=f'{folder}/{id}.wav', title=title or f'Song {id}',
                album=album, artist=artist, album_artist=artist, album_artist_tag=None,
                release_id=None, compilation=0, year='2021', art=None,
                disc_number=1, track_number=id) | kwargs


def groups(*rows):
    return {i: (identity, title, artist) for i, identity, title, artist in album_identity(rows)}


def test_normalizes_case_and_featured_artist_and_respects_editions():
    g = groups(track(1, album_artist_tag='Example'),
               track(2, artist='EXAMPLE feat. Guest', album=' MIDNIGHT '),
               track(3, artist='example', folder='/other', year='2022'),
               track(4, album='Midnight (Deluxe)'),
               track(5, artist='Unrelated', folder='/music/Unrelated/Midnight'))
    assert g[1] == g[2]
    assert len({g[i][0] for i in [1,3,4,5]}) == 4


def test_compilation_and_missing_album_artist_across_discs():
    g = groups(track(1, artist='First', album_artist_tag='Various Artists', folder='/music/Compilation/Midnight/CD 1'),
               track(2, artist='Second', folder='/music/Compilation/Midnight/Disc 2', disc_number=2),
               track(3, artist='Third', folder='/music/Compilation/Midnight', disc_number=2))
    assert len({x[0] for x in g.values()}) == 1
    assert g[1][2] == 'Various Artists'


def test_release_ids_never_merge_and_untagged_matches_only_unique_evidence():
    a = '41acb018-a569-4b69-88b6-4d72e77e1111'
    b = '41acb018-a569-4b69-88b6-4d72e77e2222'
    records = [track(1, release_id=a, folder='/music/release-a'),
               track(2, release_id=b, folder='/music/release-b'),
               track(3, folder='/music/release-a'),
               track(4, folder='/music/unknown')]
    g = groups(*records)
    assert g[1][0] == g[3][0]
    assert len({g[i][0] for i in (1,2,4)}) == 3
    assert groups(*reversed(records)) == g


def test_conflicting_track_positions_split_distinct_folders():
    g = groups(track(1, title='Original intro', track_number=1, folder='/music/first'),
               track(2, title='Alternative intro', track_number=1, folder='/music/second'))
    assert g[1][0] != g[2][0]


def test_same_name_in_generic_folder_does_not_merge_unrelated_artists():
    g = groups(track(1, artist='One', album='Greatest Hits', folder='/music/downloads'),
               track(2, artist='Two', album='Greatest Hits', folder='/music/downloads'))
    assert g[1][0] != g[2][0]


def test_cover_and_track_positions_can_reconcile_scattered_guest_tracks():
    g = groups(track(1, artist='Example', art='cover', folder='/music/download1'),
               track(2, artist='Example feat. Guest', art='cover', folder='/music/download2'),
               track(3, artist='Guest', art='cover', folder='/music/download3'))
    assert len({x[0] for x in g.values()}) == 1
    assert g[1][2] == 'Example'
