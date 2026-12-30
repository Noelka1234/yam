part of 'shell.dart';

class _Track extends StatelessWidget {
  const _Track(this.songs, this.index, {this.scope, this.playlist, this.queue = false, this.reason});
  final List<Song> songs;
  final int index;
  final Playlist? playlist;
  final String? scope;
  final bool queue;
  final String? reason;
  @override
  Widget build(BuildContext context) {
    final library = context.library;
    final player = library.player;
    final song = songs[index];
    return ValueListenableBuilder(
      valueListenable: player.selection,
      builder: (context, selected, _) {
        final active = queue
            ? index == selected.$2
            : selected.$1 == song.id;
        return ListTile(
          isThreeLine: reason != null,
          visualDensity: VisualDensity.compact,
          contentPadding: const EdgeInsets.only(left: gutter, right: 4),
          minVerticalPadding: 9,
          onTap: () => library.guard(
            () => queue
                ? player.skipToQueueItem(index)
                : player.start(songs, index, scope),
          ),
          onLongPress: () => _options(context, song, playlist: playlist),
          leading: Cover(song, size: 46),
          title: Text(
            song.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: active ? context.colors.primary : null,
            ),
          ),
          subtitle: Row(
            children: [
              if (library.has(song))
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Icon(
                    Icons.download_done,
                    size: 15,
                    color: context.colors.primary,
                    semanticLabel: 'Downloaded',
                  ),
                ),
              if (library.user.likes.contains(song.id))
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Icon(
                    Icons.favorite,
                    size: 14,
                    color: context.colors.primary,
                    semanticLabel: 'Liked',
                  ),
                ),
              Expanded(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(song.artist, style: context.note, maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                  if (reason != null) Text(reason!, style: context.note, maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                ]),
              ),
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (library.downloads.containsKey(song.id))
                SizedBox.square(
                  dimension: 17,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    value: library.downloads[song.id],
                  ),
                )
              else if (!queue)
                Text(clock(song.duration), style: context.note),
              if (queue) ...[
                IconButton(
                  onPressed: () => player.remove(index),
                  tooltip: 'Remove from queue',
                  icon: const Icon(Icons.remove_circle_outline, size: 20),
                ),
                ReorderableDragStartListener(
                  index: index,
                  child: const Padding(
                    padding: EdgeInsets.only(right: 12),
                    child: Icon(Icons.drag_handle),
                  ),
                ),
              ] else
                IconButton(
                  onPressed: () => _options(context, song, playlist: playlist),
                  tooltip: 'Song options',
                  icon: const Icon(Icons.more_horiz),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Collection extends StatelessWidget {
  const _Collection(
    this.name,
    this.tracks, {
    this.subtitle,
    this.art,
    this.artistAvatar,
    this.playlistId,
    this.mixKey,
    this.reasons = const {},
    this.liked = false,
  });
  final String name;
  final String? subtitle;
  final List<Song> tracks;
  final Song? art;
  final String? artistAvatar;
  final int? playlistId;
  final String? mixKey;
  final Map<int, List<String>> reasons;
  final bool liked;
  @override
  Widget build(BuildContext context) {
    final library = context.library;
    final list = library.user.lists
        .where((p) => p.id == playlistId)
        .firstOrNull;
    final songs = list != null
        ? library.catalogue.resolve(list.tracks)
        : liked
        ? library.catalogue.resolve(library.user.likes.toList().reversed)
        : tracks;
    final title = list?.name ?? name;
    final scope = list == null ? mixKey : 'playlist:${list.id}';
    return _Screen(
      list != null
          ? 'Playlist'
          : art == null && artistAvatar == null
          ? 'Track list'
          : 'Library',
      ListView.builder(
        itemCount: songs.length + 1,
        padding: const EdgeInsets.only(bottom: 18),
        itemBuilder: (context, index) {
          if (index > 0) {
            return _Track(
              songs,
              index - 1,
              playlist: list,
              scope: scope,
              reason: reasons[songs[index - 1].id]?.firstOrNull,
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (artistAvatar != null) ...[
                  ArtistAvatar(artistAvatar!, size: 140),
                  const SizedBox(height: 18),
                ] else if (art != null) ...[
                  Cover(art!, size: 140),
                  const SizedBox(height: 18),
                ],
                Text(title, style: context.display(40)),
                const SizedBox(height: 6),
                Text(
                  [
                    subtitle,
                    '${songs.length} song${songs.length == 1 ? '' : 's'}',
                  ].nonNulls.join(' · '),
                  style: context.note,
                ),
                if (artistAvatar != null && library.catalogue.artistPortraitCredits[artistAvatar] != null)
                  TextButton(
                    onPressed: () {
                      final credit = library.catalogue.artistPortraitCredits[artistAvatar]!;
                      const labels = {'title': 'Photo', 'creator': 'By', 'source': 'Source',
                        'license': 'License', 'license_url': 'License URL', 'changes': 'Changes'};
                      showDialog<void>(context: context, builder: (context) => AlertDialog(
                        title: const Text('Photo credit'),
                        content: SingleChildScrollView(child: SelectableText([
                          for (final entry in labels.entries)
                            if (credit[entry.key] != null) '${entry.value}: ${credit[entry.key]}',
                        ].join('\n\n'))),
                        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
                      ));
                    },
                    child: const Text('Photo credit'),
                  ),
                const SizedBox(height: 18),
                if (songs.isEmpty)
                  Text(
                    liked
                        ? 'Tap the heart on a song to save it here.'
                        : 'Choose Add to playlist from any song’s menu.',
                    style: context.note,
                  )
                else
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 9,
                    children: [
                      GlassAction.icon(
                        onPressed: () =>
                            library.guard(() => library.player.start(songs, 0, scope)),
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Play all'),
                      ),
                      IconButton(
                        tooltip: 'Shuffle play',
                        onPressed: () => library.guard(
                          () => library.player.start(List.of(songs)..shuffle(), 0, scope),
                        ),
                        icon: const Icon(Icons.shuffle),
                      ),
                      if (scope != null && library.player.supportsSmartTransitions)
                        TextButton(
                          onPressed: () => _openTransitionEditor(context, list: songs, scope: scope),
                          child: Text('Transitions · ${library.player.policyFor(scope).preset.label}'),
                        ),
                      if (!library.offline)
                        IconButton(
                          tooltip: 'Download songs',
                          icon: const Icon(Icons.download_outlined),
                          onPressed: () async {
                            final missing = songs
                                .where((s) => !library.has(s))
                                .toList();
                            if (missing.isEmpty) {
                              return library.show('Already downloaded.');
                            }
                            if (await _confirm(
                              context,
                              'Download ${missing.length} songs?',
                              'Keep Yam open until the downloads finish. This will use device storage and network data.',
                              'Download',
                            )) {
                              library.download(missing);
                            }
                          },
                        ),
                    ],
                  ),
                const SizedBox(height: 18),
                const Divider(),
              ],
            ),
          );
        },
      ),
      actions: list == null
          ? []
          : [
              IconButton(
                tooltip: 'Rename playlist',
                icon: const Icon(Icons.edit_outlined),
                onPressed: () => _playlistForm(context, list: list),
              ),
              IconButton(
                tooltip: 'Delete playlist',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  if (!await _confirm(
                    context,
                    'Delete playlist?',
                    '${list.name} will be removed. Your music files will stay on the server.',
                    'Delete',
                  )) {
                    return;
                  }
                  await library.guard(() async {
                    await library.updateList(list);
                    if (context.mounted) Navigator.pop(context);
                  });
                },
              ),
            ],
    );
  }
}

Future<void> _playlistForm(
  BuildContext context, {
  Playlist? list,
  Song? song,
}) async {
  final library = context.library;
  final form = GlobalKey<FormState>();
  String name = list?.name ?? '';
  final value = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: context.colors.surface,
      title: Text(
        list == null ? 'New playlist' : 'Rename playlist',
        style: context.display(26),
      ),
      content: Form(
        key: form,
        child: TextFormField(
          initialValue: name,
          autofocus: true,
          maxLength: 60,
          onChanged: (v) => name = v,
          decoration: const InputDecoration(labelText: 'Playlist name'),
          validator: (value) =>
              value?.trim().isEmpty == true ? 'Add a name' : null,
          onFieldSubmitted: (value) {
            if (form.currentState!.validate()) Navigator.pop(context, value);
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (form.currentState!.validate()) Navigator.pop(context, name);
          },
          child: Text(list == null ? 'Create' : 'Save'),
        ),
      ],
    ),
  );
  if (value == null) return;
  await library.guard(() async {
    if (list != null) {
      await library.updateList(list, name: value);
    } else {
      final created = await library.create(value);
      if (song != null) await library.entry(created, song);
      library.show(
        song == null ? 'Playlist created' : 'Added to ${created.name}',
      );
    }
  });
}

Future<void> _chooseList(BuildContext context, Song song) async {
  final library = context.library;
  if (library.user.lists.isEmpty) return _playlistForm(context, song: song);
  final id = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(title: Text('Add to playlist', style: context.display(26))),
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('New playlist'),
            onTap: () => Navigator.pop(context, 0),
          ),
          for (final list in library.user.lists)
            ListTile(
              leading: Icon(
                list.tracks.contains(song.id) ? Icons.check : Icons.queue_music,
              ),
              title: Text(list.name),
              enabled: !list.tracks.contains(song.id),
              onTap: () => Navigator.pop(context, list.id),
            ),
        ],
      ),
    ),
  );
  if (id == null || !context.mounted) return;
  if (id == 0) return _playlistForm(context, song: song);
  await library.guard(() async {
    final list = library.user.lists.firstWhere((p) => p.id == id);
    await library.entry(list, song);
    library.show('Added to ${list.name}');
  });
}

Future<void> _radio(BuildContext context, Song song) async {
  final library = context.library;
  await library.guard(() async {
    final tracks = await library.radio(song);
    if (context.mounted) {
      await context.open(
        _Collection(
          'Song Radio',
          mixKey: 'mix:radio:${song.id}',
          tracks,
          subtitle: 'Based on ${song.title} · ${song.artist}',
        ),
      );
    }
  });
}

Future<void> _options(
  BuildContext context,
  Song song, {
  Playlist? playlist,
}) async {
  final library = context.library;
  final liked = library.user.likes.contains(song.id);
  final downloaded = library.has(song);
  final offline = library.offline;
  final actions = <(IconData, String, VoidCallback)>[
    if (!offline)
      (
        liked ? Icons.favorite : Icons.favorite_outline,
        liked ? 'Unlike' : 'Like song',
        () => library.guard(() => library.like(song)),
      ),
    (
      Icons.skip_next,
      'Play next',
      () {
        library.player.add(song, next: true);
        library.show('Playing next');
      },
    ),
    (
      Icons.queue_music,
      'Add to queue',
      () {
        library.player.add(song);
        library.show('Added to queue');
      },
    ),
    if (!offline)
      (Icons.playlist_add, 'Add to playlist', () => _chooseList(context, song)),
    if (playlist != null)
      (
        Icons.playlist_remove,
        'Remove from playlist',
        () => library.guard(() => library.entry(playlist, song, remove: true)),
      ),
    if (!offline)
      (Icons.radio_outlined, 'Song Radio', () => _radio(context, song)),
    if (downloaded)
      (
        Icons.download_done,
        'Remove download',
        () => library.guard(() => library.removeDownload(song)),
      )
    else if (!offline)
      (
        Icons.download_outlined,
        'Download',
        () {
          library.download([song]);
          library.show('Saving ${song.title}');
        },
      ),
    (Icons.album_outlined, 'View album', () => _album(context, song)),
    (Icons.person_outline, 'View artist', () => _artist(context, song)),
  ];
  final choice = await showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .82,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: Cover(song),
              title: Text(
                song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${song.artist}\n${song.details}',
                style: context.note,
              ),
            ),
            const SizedBox(height: 12),
            const Divider(),
            for (final (index, (icon, label, _)) in actions.indexed)
              ListTile(
                leading: Icon(icon),
                title: Text(label),
                onTap: () => Navigator.pop(context, index),
              ),
          ],
        ),
      ),
    ),
  );
  if (choice != null && context.mounted) {
    try {
      actions[choice].$3();
    } on Failure catch (e) {
      library.show(e.message);
    }
  }
}

class _Downloads extends StatelessWidget {
  const _Downloads();
  @override
  Widget build(BuildContext context) {
    final library = context.library;
    final songs = library.saved;
    final active = library.downloads;
    return _Screen(
      'Downloads',
      ListView.builder(
        itemCount: songs.length + 1,
        itemBuilder: (context, index) {
          if (index > 0) return _Track(songs, index - 1);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Heading('On this device'),
              Padding(
                padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 16),
                child: Text(
                  'Listen without your server. Downloads are removed on sign-out and may be cleared if the device needs space.',
                  style: context.note,
                ),
              ),
              if (active.isNotEmpty) ...[
                ListTile(
                  title: Text('${active.length} remaining'),
                  subtitle: Text(
                    library.catalogue.songs[active.keys.first]?.title ??
                        'Downloading',
                  ),
                  trailing: TextButton(
                    onPressed: active.length > 1 ? library.cancelPending : null,
                    child: const Text('Cancel pending'),
                  ),
                ),
                LinearProgressIndicator(value: active.values.first),
                const SizedBox(height: 12),
              ],
              if (songs.isEmpty && active.isEmpty)
                const Notice(
                  'No downloads yet',
                  'Choose Download from a song’s menu.',
                  icon: Icons.file_download_outlined,
                ),
              if (songs.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(gutter, 6, gutter, 16),
                  child: GlassAction.icon(
                    onPressed: () =>
                        library.guard(() => library.player.start(songs)),
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Play all'),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
