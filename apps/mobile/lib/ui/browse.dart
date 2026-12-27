part of 'shell.dart';

void _album(BuildContext context, Song song) {
  final library = context.library;
  final songs = library.catalogue.albums[song.albumKey] ?? [song];
  context.open(
    _Collection(
      song.albumTitle,
      songs,
      subtitle: [song.albumDisplayArtist, song.year].nonNulls.join(' · '),
      art: songs.firstWhere((s) => s.art != null, orElse: () => song),
    ),
  );
}

void _artist(BuildContext context, Song song, {String? name}) {
  final artist = name ?? song.browseArtists.first;
  context.open(
    _Collection(
      artist,
      context.library.catalogue.artists[artist] ?? [song],
      art: song,
    ),
  );
}

String _artists(Iterable<Song> songs) =>
    songs.map((t) => t.artist).toSet().take(3).join(' · ');
String _mixNote(Mix mix, List<Song> songs) => switch (mix.title) {
  'Workout' => 'Up-tempo and high energy',
  'Focus' => 'Steady levels and a gentler pace',
  'Chill' => 'Softer sounds and slower beats',
  'On Rotation' => 'Recent favorites and familiar sounds',
  'Discover' => 'Outside your recent rotation',
  _ => _artists(songs),
};

class _Home extends StatefulWidget {
  const _Home();
  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  int selected = 0;
  @override
  Widget build(BuildContext context) {
    final library = context.library, catalogue = library.catalogue;
    final options = library.daily.isEmpty ? library.personal : library.daily;
    final mix = options.isEmpty ? null : options[selected % options.length];
    final picks = catalogue.resolve(mix?.tracks ?? []);
    final recent = catalogue.resolve(library.user.history.toSet().take(6));
    final tracks = recent.isEmpty
        ? catalogue.songs.values.take(6).toList()
        : recent;
    final albums = catalogue.albums.values.take(14).toList();
    final wide = MediaQuery.sizeOf(context).width > 620;
    final actions = mix == null
        ? null
        : Wrap(
            spacing: 14,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              GlassAction.icon(
                onPressed: () =>
                    library.guard(() => library.player.start(picks)),
                icon: const Icon(Icons.play_arrow, size: 20),
                label: const Text('Play mix'),
              ),
              TextButton.icon(
                onPressed: () => context.open(
                  _Collection(mix.title, picks, subtitle: _artists(picks)),
                ),
                label: const Text('Track list'),
                icon: const Icon(Icons.arrow_forward, size: 17),
                iconAlignment: IconAlignment.end,
              ),
            ],
          );
    return ListView(
      key: const PageStorageKey('home'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (library.offline)
          _offline(context)
        else if (mix != null && picks.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (context, bounds) {
                    final size = math.min(
                      wide ? 176.0 : 206.0,
                      bounds.maxWidth * .36,
                    );
                    return Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                mix.title,
                                style: context.display(
                                  bounds.maxWidth < 345 ? 31 : 38,
                                ),
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _artists(picks),
                                style: context.note,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (wide && actions != null) ...[
                                const SizedBox(height: 20),
                                actions,
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 14),
                        Sleeve(selected, size: size),
                      ],
                    );
                  },
                ),
                if (!wide && actions != null) ...[
                  const SizedBox(height: 20),
                  actions,
                ],
                const SizedBox(height: 24),
                const Divider(),
                if (options.length > 1)
                  Row(
                    children: [
                      for (final (i, option) in options.indexed)
                        Expanded(
                          child: Semantics(
                            selected: selected % options.length == i,
                            label: option.title,
                            button: true,
                            child: InkWell(
                              onTap: () => setState(() => selected = i),
                              child: Container(
                                height: 48,
                                alignment: Alignment.centerLeft,
                                decoration: BoxDecoration(
                                  border: Border(
                                    bottom: BorderSide(
                                      width: 2,
                                      color: selected % options.length == i
                                          ? context.colors.primary
                                          : Colors.transparent,
                                    ),
                                  ),
                                ),
                                child: Text(
                                  '0${i + 1}  ${catalogue.songs[option.tracks.first]?.artist ?? option.title}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12,
                                    color: selected % options.length == i
                                        ? context.colors.primary
                                        : context.muted,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                if (options.length > 1) const Divider(),
              ],
            ),
          )
        else if (catalogue.songs.isEmpty)
          Notice(
            'Your library is empty',
            'Add audio files to a mounted music folder. Pull down to refresh.',
            action: TextButton.icon(
              onPressed: () => library.guard(library.refresh),
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh library'),
            ),
          ),
        if (!library.offline)
          _line(context, Icons.insights, 'Yam Replay',
              () => context.open(const _Replay()),
              subtitle: 'Your last 7 or 30 listening days'),
        if (albums.isNotEmpty) ...[
          Heading(
            library.offline ? 'Downloaded albums' : 'Recently added',
            action: 'All albums',
            onTap: () => context.open(const _Albums()),
          ),
          SizedBox(
            height: 208,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: albums.length,
              padding: const EdgeInsets.symmetric(horizontal: gutter),
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) =>
                  _AlbumTile(albums[index].firstWhere((s) => s.art != null, orElse: () => albums[index].first), 146),
            ),
          ),
          Heading(
            library.offline
                ? 'On this device'
                : recent.isEmpty
                ? 'Songs'
                : 'Recently played',
            action: 'Shuffle',
            onTap: () => library.guard(
              () => library.player.start(
                catalogue.songs.values.toList()..shuffle(),
              ),
            ),
          ),
          for (final (i, _) in tracks.indexed) _Track(tracks, i),
        ],
        if (!library.offline && catalogue.songs.isNotEmpty) _djControls(context),
      ],
    );
  }
}

Widget _offline(BuildContext context) => Notice(
  'Offline listening',
  'Only songs saved on this device are available. Reconnect for the full library.',
  icon: Icons.cloud_off_outlined,
  action: TextButton(
    onPressed: () => context.open(const _Downloads()),
    child: const Text('View downloads'),
  ),
);

Widget _djControls(BuildContext context) {
  final library = context.library;
  return ListenableBuilder(
    listenable: library.player,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Heading('Yam DJ'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: gutter),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('A session that learns as you listen. Choose a mood or let Yam decide.',
                  style: context.note),
              const SizedBox(height: 12),
              Text('Listening style for the next session', style: context.note),
              Wrap(
                spacing: 8,
                children: [
                  for (final (style, title) in const [
                    ('familiar', 'More familiar'), ('balanced', 'Balanced'),
                    ('discover', 'Discover more'),
                  ])
                    ChoiceChip(
                      label: Text(title),
                      selected: library.player.djDiscovery == style,
                      onSelected: (_) => library.player.selectDjDiscovery(style),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (mood, title) in const [
                    ('auto', 'For me'), ('chill', 'Chill'),
                    ('focus', 'Focus'), ('workout', 'Workout'),
                  ])
                    ActionChip(
                      avatar: const Icon(Icons.play_arrow, size: 18),
                      label: Text(title),
                      onPressed: () => library.guard(() =>
                          library.player.startDj(mood, library.catalogue,
                              discovery: library.player.djDiscovery)),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Mixes extends StatelessWidget {
  const _Mixes();
  @override
  Widget build(BuildContext context) {
    final library = context.library;
    if (library.offline) return ListView(children: [_offline(context)]);
    final sections = [
      ('Daily mixes', library.daily),
      ('For you', library.personal),
      ('By mood', library.moods),
    ];
    return ListView(
      key: const PageStorageKey('mixes'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 28),
      children: [
        if (library.catalogue.songs.isNotEmpty) _djControls(context),
        for (final (title, mixes) in sections)
          if (mixes.isNotEmpty) ...[
            Heading(title),
            for (final mix in mixes)
              Builder(
                builder: (context) {
                  final list = library.catalogue.resolve(mix.tracks);
                  if (list.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: gutter),
                    child: Column(
                      children: [
                        const Divider(),
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 8,
                          ),
                          leading: Cover(list.first, size: 54),
                          title: Text(
                            mix.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            _mixNote(mix, list),
                            style: context.note,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 2,
                          ),
                          trailing: IconButton(
                            tooltip: 'Play ${mix.title}',
                            icon: const Icon(Icons.play_arrow_rounded),
                            onPressed: () =>
                                library.guard(() => library.player.start(list)),
                          ),
                          onTap: () => context.open(
                            _Collection(
                              mix.title,
                              list,
                              subtitle: _mixNote(mix, list),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
          ],
        if (library.moods.isEmpty)
          const Notice(
            'Sound-based mixes',
            'Daily and mood mixes appear as Yam analyzes your library. Pull down to refresh.',
          ),
        const Padding(
          padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
          child: Text(
            'Choose Song Radio in any song’s menu for a mix with a similar sound.',
          ),
        ),
      ],
    );
  }
}

class _Search extends StatefulWidget {
  const _Search({this.externalTerm});
  // On iPhone the persistent search field is in the top navigation area.
  final String? externalTerm;
  @override
  State<_Search> createState() => _SearchState();
}

class _SearchState extends State<_Search> {
  final field = TextEditingController();
  String term = '';
  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = context.library;
    final activeTerm = widget.externalTerm ?? term;
    final result = activeTerm.isEmpty
        ? library.catalogue.resolve(library.user.history.toSet())
        : library.catalogue.find(activeTerm);
    return Column(
      children: [
        if (widget.externalTerm == null)
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 12),
            child: TextField(
              autofocus: true,
              controller: field,
              autocorrect: false,
              decoration: InputDecoration(
                hintText: 'Songs, albums, artists, genres',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: term.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          field.clear();
                          setState(() => term = '');
                        },
                        icon: const Icon(Icons.close),
                      ),
              ),
              onChanged: (text) => setState(() => term = text.trim()),
            ),
          ),
        Expanded(
          child: ListView.builder(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            itemCount: result.length + 1,
            itemBuilder: (context, i) => i == 0
                ? result.isEmpty
                      ? Notice(
                          activeTerm.isEmpty ? 'Search your library' : 'No results',
                          'Try a song, artist or album name.',
                          icon: Icons.search,
                        )
                      : Heading(
                          activeTerm.isEmpty
                              ? 'Recently played'
                              : '${result.length} result${result.length == 1 ? '' : 's'}',
                        )
                : _Track(result, i - 1),
          ),
        ),
      ],
    );
  }
}

class _LibraryPage extends StatelessWidget {
  const _LibraryPage();
  @override
  Widget build(BuildContext context) {
    final library = context.library;
    final catalogue = library.catalogue, user = library.user;
    return ListView(
      key: const PageStorageKey('library'),
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        const Heading('Your library'),
        _line(
          context,
          Icons.download_done_outlined,
          'Downloads',
          () => context.open(const _Downloads()),
          count: library.saved.length,
        ),
        if (!library.offline) ...[
          _line(
            context,
            Icons.favorite_border,
            'Liked songs',
            () =>
                context.open(_Collection('Liked songs', const [], liked: true)),
            count: user.likes.length,
          ),
          _line(
            context,
            Icons.history,
            'Recently played',
            () => context.open(
              _Collection('Recently played', catalogue.resolve(user.history)),
            ),
            count: user.history.length,
          ),
        ],
        _line(
          context,
          Icons.music_note_outlined,
          'Songs',
          () => context.open(
            _Collection('Songs', catalogue.songs.values.toList()),
          ),
          count: catalogue.songs.length,
        ),
        _line(
          context,
          Icons.album_outlined,
          'Albums',
          () => context.open(const _Albums()),
          count: catalogue.albums.length,
        ),
        _line(
          context,
          Icons.person_outline,
          'Artists',
          () => context.open(const _Artists()),
          count: catalogue.artists.length,
        ),
        if (!library.offline) ...[
          Heading(
            'Playlists',
            action: 'New playlist',
            onTap: () => _playlistForm(context),
          ),
          for (final list in user.lists)
            _line(
              context,
              Icons.queue_music_outlined,
              list.name,
              () => context.open(
                _Collection(list.name, const [], playlistId: list.id),
              ),
              count: list.tracks.length,
            ),
          if (user.lists.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: gutter),
              child: Text(
                'Create a playlist here or add a song from its menu.',
                style: context.note,
              ),
            ),
        ],
        const SizedBox(height: 36),
      ],
    );
  }
}

class _AlbumTile extends StatelessWidget {
  const _AlbumTile(this.song, this.size);
  final Song song;
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    child: InkWell(
      onTap: () => _album(context, song),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Cover(song, size: size),
          const SizedBox(height: 8),
          Text(
            song.albumTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Text(
            song.albumDisplayArtist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.note,
          ),
        ],
      ),
    ),
  );
}

class _Albums extends StatelessWidget {
  const _Albums();
  @override
  Widget build(BuildContext context) {
    final albums =
        context.library.catalogue.albums.values
            .map((list) => list.firstWhere((s) => s.art != null, orElse: () => list.first))
            .toList()
          ..sort(
            (a, b) => a.albumTitle.toLowerCase().compareTo(b.albumTitle.toLowerCase()),
          );
    return _Screen(
      'Albums',
      LayoutBuilder(
        builder: (context, bounds) {
          final columns = math.max(2, bounds.maxWidth ~/ 190);
          final size =
              (bounds.maxWidth - gutter * 2 - 14 * (columns - 1)) / columns;
          return GridView.builder(
            padding: const EdgeInsets.all(gutter),
            itemCount: albums.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisExtent: size + 80,
              crossAxisSpacing: 14,
            ),
            itemBuilder: (context, index) => _AlbumTile(albums[index], size),
          );
        },
      ),
    );
  }
}

class _Artists extends StatelessWidget {
  const _Artists();
  @override
  Widget build(BuildContext context) {
    final artists = context.library.catalogue.artists.entries.toList()
      ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
    return _Screen(
      'Artists',
      ListView.builder(
        itemCount: artists.length,
        itemBuilder: (context, index) {
          final entry = artists[index];
          return ListTile(
            leading: ClipOval(child: Cover(entry.value.first, size: 46)),
            title: Text(entry.key),
            subtitle: Text('${entry.value.length} songs'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _artist(context, entry.value.first, name: entry.key),
          );
        },
      ),
    );
  }
}
