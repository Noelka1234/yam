part of 'shell.dart';

/// The artist view is a catalogue view, not a streaming-service profile.
/// Everything except the optional private listening totals is already local.
class _ArtistPage extends StatefulWidget {
  const _ArtistPage(this.name);
  final String name;

  @override
  State<_ArtistPage> createState() => _ArtistPageState();
}

class _ArtistPageState extends State<_ArtistPage> {
  Object? identity;
  Future<Json>? stats;
  int discLimit = 12, appearanceLimit = 12, collaboratorLimit = 12;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final library = context.library;
    final client = library.api;
    final next = (client, library.profile?.key, library.offline);
    if (identity != next) {
      identity = next;
      stats = client == null || library.offline ? null :
          client.get('artists/stats?name=${Uri.encodeQueryComponent(widget.name)}');
    }
  }

  Widget heading(BuildContext context, String title, String note) => Padding(
    padding: const EdgeInsets.only(top: 26, bottom: 10),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: context.display(23)),
      const SizedBox(height: 4),
      Text(note, style: context.note),
    ]),
  );

  Widget releases(BuildContext context, List<Song> items, int limit, VoidCallback more) =>
    Column(children: [
      for (final song in items.take(limit))
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Cover(song, size: 56),
          title: Text(song.albumTitle, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text([song.albumDisplayArtist, song.year].nonNulls.join(' · '),
            maxLines: 1, overflow: TextOverflow.ellipsis, style: context.note),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _album(context, song),
        ),
      if (items.length > limit)
        Align(alignment: Alignment.centerLeft,
          child: TextButton(onPressed: more, child: const Text('Show more releases'))),
    ]);

  @override
  Widget build(BuildContext context) {
    final library = context.library;
    final songs = library.catalogue.artists[widget.name] ?? const <Song>[];
    final grouped = <(String, String), Song>{};
    final collaborators = <String, int>{};
    for (final song in songs) {
      final release = library.catalogue.albums[song.albumKey] ?? [song];
      grouped.putIfAbsent(song.albumKey, () =>
          release.firstWhere((s) => s.art != null, orElse: () => release.first));
      for (final name in song.browseArtists.toSet()) {
        if (name != widget.name) {
          collaborators.update(name, (count) => count + 1, ifAbsent: () => 1);
        }
      }
    }
    final allReleases = grouped.values.toList()..sort((a, b) {
      final date = (b.year ?? '').compareTo(a.year ?? '');
      return date != 0 ? date : a.albumTitle.compareTo(b.albumTitle);
    });
    final discography = allReleases.where((s) =>
      s.albumDisplayArtist.trim().toLowerCase() == widget.name.trim().toLowerCase()).toList();
    final appearances = allReleases.where((s) => !discography.contains(s)).toList();
    final related = collaborators.entries.toList()..sort((a, b) {
      final count = b.value.compareTo(a.value);
      return count != 0 ? count : a.key.compareTo(b.key);
    });
    final liked = songs.where((s) => library.user.likes.contains(s.id)).length;
    final credit = library.catalogue.artistPortraitCredits[widget.name];
    final byId = {for (final song in songs) song.id: song};

    return _Screen('Library', ListView.builder(
      padding: const EdgeInsets.only(bottom: 18),
      itemCount: songs.length + 1,
      itemBuilder: (context, index) {
        if (index > 0) {
          return _Track(songs, index - 1);
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ArtistAvatar(widget.name, size: 140),
            const SizedBox(height: 18),
            Text('ARTIST · YOUR LIBRARY', style: context.note),
            const SizedBox(height: 5),
            Text(widget.name, style: context.display(40)),
            const SizedBox(height: 7),
            Text('${songs.length} songs · ${allReleases.length} releases · $liked liked', style: context.note),
            if (credit != null)
              TextButton(onPressed: () {
                const labels = {'title':'Photo','creator':'By','source':'Source',
                  'license':'License','license_url':'License URL','changes':'Changes'};
                showDialog<void>(context: context, builder: (context) => AlertDialog(
                  title: const Text('Photo credit'),
                  content: SingleChildScrollView(child: SelectableText([
                    for (final label in labels.entries)
                      if (credit[label.key] != null) '${label.value}: ${credit[label.key]}',
                  ].join('\n\n'))),
                  actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
                ));
              }, child: const Text('Photo credit')),
            const SizedBox(height: 18),
            if (songs.isEmpty)
              Text('No songs by this artist are available in your library.', style: context.note)
            else
              Wrap(spacing: 9, crossAxisAlignment: WrapCrossAlignment.center, children: [
                GlassAction.icon(onPressed: () => library.guard(() => library.player.start(songs, 0)),
                  icon: const Icon(Icons.play_arrow), label: const Text('Play all')),
                IconButton(tooltip: 'Shuffle play', icon: const Icon(Icons.shuffle),
                  onPressed: () => library.guard(() => library.player.start(List.of(songs)..shuffle(), 0))),
                if (!library.offline)
                  IconButton(tooltip: 'Download songs', icon: const Icon(Icons.download_outlined),
                    onPressed: () async {
                      final missing = songs.where((s) => !library.has(s)).toList();
                      if (missing.isEmpty) {
                        return library.show('Already downloaded.');
                      }
                      if (await _confirm(context, 'Download ${missing.length} songs?',
                        'Keep Yam open until the downloads finish. This will use device storage and network data.', 'Download')) {
                        library.download(missing);
                      }
                    }),
              ]),
            heading(context, 'Your top songs', 'Ranked by completed plays on your Yam profile.'),
            if (stats == null)
              Text('Listening totals are unavailable offline.', style: context.note)
            else
              FutureBuilder<Json>(key: ValueKey(identity), future: stats, builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return Text('Loading listening totals…', style: context.note);
                }
                final result = snap.data;
                if (snap.hasError || result == null || result['artist'] != widget.name) {
                  return Text('Listening totals are unavailable.', style: context.note);
                }
                final counts = <int,int>{};
                final rows = result['topTracks'];
                if (rows is List) {
                  for (final row in rows) {
                    if (row is Map && row['id'] is int && row['plays'] is int &&
                        row['plays'] > 0 && byId.containsKey(row['id'])) {
                      counts[row['id'] as int] = row['plays'] as int;
                    }
                  }
                }
                final top = counts.keys.map((id) => byId[id]!).toList();
                if (top.isEmpty) {
                  return Text('Finish listening to a song to start your personal ranking.', style: context.note);
                }
                return Column(children: [
                  for (var i = 0; i < top.length; i++)
                    _Track(top, i, reason: '${counts[top[i].id]} completed plays'),
                ]);
              }),
            if (discography.isNotEmpty) ...[
              heading(context, 'Discography', 'Releases credited to this artist in your library.'),
              releases(context, discography, discLimit, () => setState(() => discLimit += 12)),
            ],
            if (appearances.isNotEmpty) ...[
              heading(context, 'Appears on', 'Releases credited to other artists.'),
              releases(context, appearances, appearanceLimit, () => setState(() => appearanceLimit += 12)),
            ],
            if (related.isNotEmpty) ...[
              heading(context, 'Collaborators', 'Artists credited on the same local songs.'),
              for (final entry in related.take(collaboratorLimit))
                ListTile(contentPadding: EdgeInsets.zero,
                  leading: ArtistAvatar(entry.key, size: 48), title: Text(entry.key),
                  subtitle: Text('${entry.value} shared song${entry.value == 1 ? '' : 's'}', style: context.note),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.open(_ArtistPage(entry.key))),
              if (related.length > collaboratorLimit)
                TextButton(onPressed: () => setState(() => collaboratorLimit += 12), child: const Text('Show more collaborators')),
            ],
            heading(context, 'All songs', 'Every matching song in your library.'),
          ]),
        );
      },
    ));
  }
}
