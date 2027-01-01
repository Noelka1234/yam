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
  context.open(_ArtistPage(artist));
}

String _artists(Iterable<Song> songs) =>
    songs.map((t) => t.artist).toSet().take(3).join(' · ');
String _mixNote(Mix mix, List<Song> songs) => [
  mix.artists.isEmpty ? _artists(songs) : mix.artists.join(' · '),
  if (mix.genres.isNotEmpty) mix.genres.join(' / '),
  if (mix.duration != null) '${(mix.duration!.inSeconds / 60).round()} min',
  mix.description ?? (switch (mix.title) {
    'Workout' => 'Up-tempo and high energy',
    'Focus' => 'Steady levels and a gentler pace',
    'Chill' => 'Softer sounds and slower beats',
    'On Rotation' => 'Recent favorites and familiar sounds',
    'Discover' => 'Outside your recent rotation',
    _ => null,
  }),
].nonNulls.join(' · ');


class _Home extends StatefulWidget {
  const _Home({this.bottomInset = 0});
  // The iPhone glass chrome overlays this list. Padding its scroll CONTENT
  // rather than clipping the viewport keeps the final rows reachable.
  final double bottomInset;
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
    const albumSize = 146.0;
    final actions = mix == null
        ? null
        : Wrap(
            spacing: 14,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              GlassAction.icon(
                onPressed: () =>
                    library.guard(() => library.player.start(picks, 0, 'mix:${mix.title}')),
                icon: const Icon(Icons.play_arrow, size: 20),
                label: const Text('Play mix'),
              ),
              TextButton.icon(
                onPressed: () => context.open(
                  _Collection(mix.title, picks, mixKey: 'mix:${mix.title}', subtitle: _mixNote(mix, picks), reasons: mix.reasons),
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
      padding: EdgeInsets.only(bottom: 24 + widget.bottomInset),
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
            height: albumSize + 62,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: albums.length,
              padding: const EdgeInsets.symmetric(horizontal: gutter),
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, index) => KeyedSubtree(
                  key: ValueKey('home-album-$index'),
                  child: _AlbumTile(albums[index].firstWhere((s) => s.art != null, orElse: () => albums[index].first), albumSize),
              ),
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

Widget _djControls(BuildContext context) => const _DjCard();

class _DjCard extends StatefulWidget {
  const _DjCard();
  @override
  State<_DjCard> createState() => _DjCardState();
}

class _DjCardState extends State<_DjCard> {
  String mood = 'auto', style = 'balanced';
  DjPlan? plan;
  bool mixTransitions = true, earlyTransitions = false;
  String? error;
  bool loading = false, live = false, all = false, started = false, playing = false;
  Library? _library;
  Object? _identity;
  int _request = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final library = context.library;
    final identity = (library.api, library.profile?.key, library.offline, library.tasteRevision);
    if (_identity == identity) return;
    _identity = identity;
    _library = library;
    _request++;
    final player = library.player;
    mood = player.djMood ?? 'auto';
    style = player.djStyle ?? player.djDiscovery;
    live = player.djMood != null;
    if (live) {
      mixTransitions = player.policy.enabled;
      earlyTransitions = player.djEarlySections;
    }
    plan = null; error = null; loading = false; started = false; all = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !live && !started) unawaited(_preview());
    });
  }

  Future<void> _preview() async {
    final library = _library!;
    final request = ++_request;
    setState(() {
      loading = true; live = false; plan = null; error = null; all = false; started = true;
    });
    try {
      final result = await library.player.previewDj(mood, library.catalogue, discovery: style, earlyTransitions: earlyTransitions && mixTransitions);
      if (mounted && request == _request) setState(() => plan = result);
    } catch (e) {
      if (mounted && request == _request) setState(() => error = describeFailure(e));
    } finally {
      if (mounted && request == _request) setState(() => loading = false);
    }
  }

  Future<void> _play() async {
    final library = _library!;
    final current = plan;
    if (current == null || current.songs.isEmpty || playing) return;
    setState(() => playing = true);
    try {
      await library.player.startDj(mood, library.catalogue, discovery: style, preview: current,
          mixTransitions: mixTransitions, earlyTransitions: earlyTransitions);
      if (mounted && library.player.djMood != null) {
        setState(() { plan = null; live = true; all = false; });
      }
    } catch (e) {
      if (mounted) setState(() { error = describeFailure(e); plan = null; });
    } finally {
      if (mounted) setState(() => playing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final library = context.library, player = library.player;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final active = live && player.djMood != null;
        if (live && !active && !loading) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && live && player.djMood == null) unawaited(_preview());
          });
        }
        final songs = active ? player.djUpcoming : plan?.songs ?? const <Song>[];
        final visible = all ? songs : songs.take(3);
        final control = Theme.of(context).colorScheme;
        final ready = !loading && !playing && plan != null && songs.isNotEmpty;
        final content = Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Yam DJ', style: context.display(29)),
                const SizedBox(height: 12),
                Text('Made for the moment. A personal session that adapts as you listen.', style: context.note),
                const SizedBox(height: 14),
                _choice('Mood', mood, const [
                  ('auto', 'For me'), ('chill', 'Chill'), ('focus', 'Focus'), ('workout', 'Workout'),
                ], (v) { mood = v; unawaited(_preview()); }),
                const SizedBox(height: 10),
                _choice('Listening style', style, const [
                  ('familiar', 'More familiar'), ('balanced', 'Balanced'), ('discover', 'Discover more'),
                ], (v) {
                  style = v;
                  player.selectDjDiscovery(v);
                  unawaited(_preview());
                }),
                if (player.supportsSmartTransitions)
                  Material(
                    type: MaterialType.transparency,
                    child: SwitchListTile(
                      key: const ValueKey('dj-smart-mixing'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Smart mixing'),
                      subtitle: const Text('Blend compatible tracks in this DJ session.'),
                      value: active ? player.policy.enabled : mixTransitions,
                      onChanged: playing ? null : (enabled) {
                        final previousEarly = earlyTransitions;
                        setState(() {
                          mixTransitions = enabled;
                          if (!enabled) earlyTransitions = false;
                        });
                        if (active) {
                          player.applyPolicy(null, enabled
                              ? const TransitionPolicy(TransitionPreset.auto)
                              : TransitionPolicy.off);
                        } else if (previousEarly != earlyTransitions) {
                          unawaited(_preview());
                        }
                      },
                    ),
                  )
                else
                  const Padding(
                    padding: EdgeInsets.only(top: 10),
                    child: Text('Standard playback · Smart mixing is not yet available on this device.'),
                  ),
                if (player.supportsDjSections)
                  SwitchListTile(
                    key: const ValueKey('dj-early-sections'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Shorter DJ set (experimental)'),
                    subtitle: const Text('Measured section joins when verified original audio is ready.'),
                    value: active ? player.djEarlySections : earlyTransitions,
                    onChanged: active || playing || !mixTransitions ? null :
                        (enabled) { earlyTransitions = enabled; unawaited(_preview()); },
                  ),
                const SizedBox(height: 12),
                if (active) ...[
                  Text(player.playing ? 'DJ session playing' : 'DJ session paused',
                      style: context.label),
                  TextButton(onPressed: playing ? null : () => unawaited(_preview()),
                      child: const Text('Preview a new session')),
                ] else
                  SizedBox(width: double.infinity, child: GlassAction.icon(
                    onPressed: ready ? () => unawaited(_play()) : null,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Play DJ'),
                  )),
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(child: Text(active ? 'In this session' : 'Your first tracks',
                      style: Theme.of(context).textTheme.titleMedium)),
                  if (!active) TextButton(
                    onPressed: loading || playing ? null : () => unawaited(_preview()),
                    child: const Text('Refresh picks'),
                  ),
                ]),
                if (!active && earlyTransitions && plan?.preparationStatus != null)
                  Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(plan!.preparationStatus!, style: context.note)),
                if (loading) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('Choosing your tracks…'))
                else if (error != null && !active) Text(error!, style: context.note)
                else if (songs.isEmpty) Text('No eligible tracks yet. Scan or add songs, then refresh.', style: context.note)
                else ...[
                  for (final (i, song) in visible.indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Row(children: [
                        Cover(song, size: 46),
                        const SizedBox(width: 10),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text(song.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.note),
                          Text([song.album, song.year, song.genre, if (song.bpm != null) '${song.bpm} BPM'].nonNulls.join(' · '),
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: context.note),
                          Text((active ? player.djReason(song.id) : plan?.reasons(song.id) ?? const <String>[])
                              .firstOrNull ?? 'Selected for this session',
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: context.muted, fontSize: 11)),
                        ])),
                        const SizedBox(width: 6),
                        Text(active && i == 0 ? 'Current' : '${i + (active ? 0 : 1)}', style: context.note),
                      ]),
                    ),
                  if (songs.length > 3) TextButton(
                    onPressed: () => setState(() => all = !all),
                    child: Text(all ? 'Show less' : 'See all ${songs.length} tracks'),
                  ),
                ],
                const SizedBox(height: 8),
                Text(active ? 'Yam chooses more tracks as you listen.'
                    : 'These are your starting tracks. Nothing plays until you press Play DJ.',
                    style: context.note),
              ],
          ),
        );
        return Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 20, gutter, 12),
          child: context.glassEnabled
              ? GlassPanel(
                  key: const ValueKey('dj-surface'),
                  radius: 22,
                  blur: false,
                  child: content,
                )
              : DecoratedBox(
                  decoration: BoxDecoration(
                    color: control.surface.withValues(alpha: .76),
                    border: Border.all(color: control.outlineVariant),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: content,
                ),
        );
      },
    );
  }

  Widget _choice(String label, String selected, List<(String, String)> options, void Function(String) change) =>
      DropdownButtonFormField<String>(
        key: ValueKey('dj-$label-$selected'),
        initialValue: selected,
        isExpanded: true,
        decoration: InputDecoration(labelText: label, contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
        items: [for (final (value, title) in options) DropdownMenuItem(value: value, child: Text(title))],
        onChanged: playing ? null : (value) { if (value != null && value != selected) change(value); },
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
        ListTile(leading: const Icon(Icons.tune), title: const Text('Your music taste'),
          subtitle: const Text('Favorite artists, genres and imported preferences'),
          onTap: () => context.open(const _TasteProfile())),
        if (library.catalogue.songs.isNotEmpty)
          ListTile(
            leading: const Icon(Icons.timer_outlined),
            title: const Text('Timed mix'),
            subtitle: const Text('Preview whole songs for the time you have'),
            onTap: () => context.open(const _TimedMix()),
          ),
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
                                library.guard(() => library.player.start(list, 0, 'mix:${mix.title}')),
                          ),
                          onTap: () => context.open(
                            _Collection(
                              mix.title,
                              list,
                              mixKey: 'mix:${mix.title}',
                              subtitle: _mixNote(mix, list),
                              reasons: mix.reasons,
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
            leading: ArtistAvatar(entry.key, size: 46),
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
