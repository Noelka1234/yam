part of 'shell.dart';

class _Settings extends StatelessWidget {
  const _Settings();
  @override
  Widget build(BuildContext context) {
    final library = context.library, user = library.user;
    final scan = library.scan;
    final theme = library.previewTheme ?? user.theme;
    final analysis = scan?['analysis'];
    final done = analysis?['done'] ?? 0, total = analysis?['total'] ?? 0;
    final failed = analysis?['failed'] ?? 0;
    return _Screen(
      'Settings',
      ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 26, gutter, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(user.name, style: context.display(38)),
                const SizedBox(height: 6),
                Text(library.server, style: context.note),
                if (library.offline) Text('Offline', style: context.note),
              ],
            ),
          ),
          const Divider(),
          if (library.player.supportsGapless) ...[
            const Heading('Playback transitions'),
            ListenableBuilder(
              listenable: library.player,
              builder: (context, _) => SwitchListTile(
                title: const Text('Gapless playback'),
                subtitle: const Text(
                  'Join prepared files without overlap. Choose fades inside each playlist or mix.',
                ),
                value: library.player.gapless,
                onChanged: (enabled) => library.guard(
                  () => library.setGapless(enabled),
                ),
              ),
            ),
          ],
          const Heading('Autoplay'),
          ListenableBuilder(
            listenable: library.player,
            builder: (context, _) => SwitchListTile(
              title: const Text('Continue with similar songs'),
              subtitle: const Text('After an album or queue finishes, find related songs on your Yam server.'),
              value: library.player.autoplay,
              onChanged: (value) => library.guard(() => library.setAutoplay(value)),
            ),
          ),
          if (!library.offline) ...[
            const Heading('Music taste'),
            ListTile(leading: const Icon(Icons.tune), title: const Text('Manage music taste'),
              subtitle: const Text('Personalize your DJ and Daily Mixes'),
              onTap: () => context.open(const _TasteProfile())),
            const Heading('Appearance'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: gutter),
              child: Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Transparent'),
                    selected: glassModes.containsKey(theme),
                    onSelected: (_) => library.guard(() => library.setTheme(
                      glassModes.containsKey(theme) ? theme : 'glass',
                    )),
                  ),
                  for (final name in ['paper', 'ember', 'lagoon'])
                    ChoiceChip(
                      label: Text(name[0].toUpperCase() + name.substring(1)),
                      selected: theme == name,
                      onSelected: (_) =>
                          library.guard(() => library.setTheme(name)),
                    ),
                ],
              ),
            ),
            if (glassModes.containsKey(theme))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: gutter),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final entry in glassModes.entries)
                          ChoiceChip(
                            label: Text(entry.value),
                            selected: theme == entry.key,
                            onSelected: (_) => library.guard(() => library.setTheme(entry.key)),
                          ),
                      ],
                    ),
                    Text(
                      'The artwork lights the background; glass controls become solid when high contrast or reduced motion is enabled.',
                      style: context.note,
                    ),
                    if (library.savingAppearance)
                      const Text('Saving appearance…'),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: gutter),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () =>
                      library.guard(() => library.setTheme('glass')),
                  child: const Text('Reset to Transparent'),
                ),
              ),
            ),
            const Heading('Playback'),
            _line(
              context,
              Icons.tune,
              'Equalizer',
              () => context.open(const _Equalizer()),
              subtitle: user.eq.enabled
                  ? 'On · MP3 at 192 kbps'
                  : 'Off · Original audio',
            ),
            const Heading('Move playback between devices'),
            _line(
              context,
              Icons.devices,
              'Send to another device',
              () async {
                if (library.player.current == null) {
                  library.show('Choose a song first.');
                  return;
                }
                if (await _confirm(context, 'Send playback to another device?',
                    'Playback pauses here. Your queue and exact position replace any pending transfer for your profile and stay ready for 24 hours.',
                    'Pause and send')) {
                  await library.guard(library.player.sendHandoff);
                }
              },
            ),
            _line(
              context,
              Icons.play_circle_outline,
              'Resume here',
              () => library.guard(() async {
                final preview = await library.online.get('handoff');
                if (preview['pending'] != true) {
                  library.show('No pending transfer. Send from your other device first.');
                  return;
                }
                if (!context.mounted) return;
                final song = preview['song'] as Json;
                final at = clock(seconds(preview['position'] as num));
                if (await _confirm(context, 'Resume playback here?',
                    "${song['title']} · ${song['artist']} at $at · ${preview['count']} songs. This replaces this device's current queue. Other devices are not remotely stopped.",
                    'Resume here')) {
                  await library.player.resumeHandoff(preview, library.catalogue);
                }
              }),
            ),
            const Heading('Library'),
            Padding(
              padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${library.catalogue.songs.length} songs · ${library.catalogue.albums.length} albums',
                  ),
                  if (total > 0) ...[
                    const SizedBox(height: 6),
                    Text(
                      '${done - failed} of $total analyzed${failed > 0 ? ' · $failed failed' : ''}',
                      style: context.note,
                    ),
                    if (done < total) ...[
                      const SizedBox(height: 8),
                      LinearProgressIndicator(value: done / total),
                    ],
                  ],
                  if (scan?['unavailable'] != null && scan!['unavailable'] > 0)
                    Text(
                      "${scan['unavailable']} unavailable. Check your music mount.",
                      style: context.note,
                    ),
                ],
              ),
            ),
            if (user.admin)
              _line(
                context,
                Icons.refresh,
                'Scan library',
                () => library.guard(() async {
                  await library.online.send('scan');
                  library.show('Scanning music folders…');
                }),
              ),
          ] else
            _line(
              context,
              Icons.wifi,
              'Reconnect',
              () => library.guard(library.reconnect),
            ),
          _line(
            context,
            Icons.download_done,
            'Downloads',
            () => context.open(const _Downloads()),
            count: library.saved.length,
          ),
          const SizedBox(height: 12),
          const Divider(),
          _line(context, Icons.logout, 'Sign out or change server', () async {
            if (await _confirm(
              context,
              'Sign out?',
              'This stops playback and removes this profile’s downloads from the device.',
              'Sign out',
            )) {
              await library.guard(library.logout);
            }
          }),
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 12, gutter, 8),
            child: Text(
              'Manage profiles, passwords and web customizations in Yam’s browser settings.',
              style: context.note,
            ),
          ),
          _line(
            context,
            Icons.info_outline,
            'Open-source licenses',
            () => showLicensePage(context: context, applicationName: 'Yam'),
          ),
        ],
      ),
    );
  }
}

class _Equalizer extends StatefulWidget {
  const _Equalizer();
  @override
  State<_Equalizer> createState() => _EqualizerState();
}

class _EqualizerState extends State<_Equalizer> {
  static const presets = {
    'Flat': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    'Bass': [6, 5, 4, 2, 0, 0, 0, 0, 0, 0],
    'Vocal': [-3, -2, -1, 0, 1, 3, 4, 2, 0, -1],
    'Bright': [-1, -1, 0, 0, 0, 1, 2, 3, 4, 4],
    'Warm': [2, 3, 3, 2, 1, 0, -1, -1, -1, -2],
  };
  static const hz = [
    '32',
    '64',
    '125',
    '250',
    '500',
    '1k',
    '2k',
    '4k',
    '8k',
    '16k',
  ];
  late List<int> bands;
  bool enabled = false, ready = false, saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ready) return;
    final eq = context.library.user.eq;
    bands = List.of(eq.bands);
    enabled = eq.enabled;
    ready = true;
  }

  @override
  Widget build(BuildContext context) {
    final library = context.library;
    return _Screen(
      'Equalizer',
      ListView(
        padding: const EdgeInsets.fromLTRB(gutter, 16, gutter, 32),
        children: [
          Row(
            children: [
              Expanded(child: Text('10 bands', style: context.display(32))),
              Switch(
                value: enabled,
                onChanged: (v) => setState(() => enabled = v),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Applies to your profile when saved. Supported Android devices apply EQ locally, including offline files. Other devices use server conversion for streamed songs.',
            style: context.note,
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 6,
            children: [
              for (final preset in presets.entries)
                ChoiceChip(
                  label: Text(preset.key),
                  selected: bands.join(',') == preset.value.join(','),
                  onSelected: (_) => setState(() {
                    enabled = true;
                    bands = List.of(preset.value);
                  }),
                ),
            ],
          ),
          const SizedBox(height: 10),
          for (int i = 0; i < bands.length; i++)
            Row(
              children: [
                SizedBox(
                  width: 56,
                  child: Text('${hz[i]} Hz', style: context.note),
                ),
                Expanded(
                  child: Slider(
                    value: bands[i].toDouble(),
                    min: -12,
                    max: 12,
                    divisions: 24,
                    label: '${bands[i]} dB',
                    semanticFormatterCallback: (v) =>
                        '${hz[i]} Hertz, ${v.round()} decibels',
                    onChanged: (v) => setState(() {
                      bands[i] = v.round();
                      enabled = true;
                    }),
                  ),
                ),
                SizedBox(
                  width: 55,
                  child: Text(
                    '${bands[i] > 0 ? '+' : ''}${bands[i]} dB',
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: saving
              ? null
              : () async {
                  setState(() => saving = true);
                  await library.guard(() async {
                    await library.equalizer(
                      CurveSettings(enabled, List.of(bands)),
                    );
                    if (context.mounted) Navigator.pop(context);
                    library.show('Equalizer saved');
                  });
                  if (mounted) setState(() => saving = false);
                },
          child: Text(saving ? 'Saving…' : 'Save'),
        ),
      ],
    );
  }
}


class _TasteProfile extends StatefulWidget {
  const _TasteProfile();
  @override
  State<_TasteProfile> createState() => _TasteProfileState();
}

class _TasteProfileState extends State<_TasteProfile> {
  final artists = TextEditingController();
  final genres = TextEditingController();
  Json? data;
  Object? loadedProfile;
  String? error;
  bool started = false, busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!started) {
      started = true;
      WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) unawaited(_load()); });
    }
  }

  @override
  void dispose() {
    artists.dispose();
    genres.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final library = context.library;
    setState(() { busy = true; error = null; });
    try {
      final client = library.online;
      final value = await client.get('taste');
      if (!mounted || library.api != client) return;
      setState(() {
        data = value;
        loadedProfile = client;
        artists.text = (value['manual']['artists'] as List).join('\n');
        genres.text = (value['manual']['genres'] as List).join('\n');
      });
    } catch (e) {
      if (mounted) setState(() => error = describeFailure(e));
    } finally { if (mounted) setState(() => busy = false); }
  }

  List<String> _names(String text) => text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

  Future<void> _save({bool remove = false}) async {
    final library = context.library;
    setState(() { busy = true; error = null; });
    try {
      final client = library.online;
      if (client != loadedProfile) {
        setState(() { data = null; error = 'Profile changed. Open music taste again.'; });
        return;
      }
      final value = remove
        ? await client.send('taste/spotify', method: 'DELETE')
        : await client.send('taste/manual', method: 'PUT', data: {
          'artists': _names(artists.text), 'genres': _names(genres.text),
        });
      if (!mounted || library.api != client) return;
      setState(() => data = value);
      await library.tasteChanged();
      if (mounted) library.show(remove ? 'Imported taste removed' : 'Music taste saved');
    } catch (e) {
      if (mounted) setState(() => error = describeFailure(e));
    } finally { if (mounted) setState(() => busy = false); }
  }

  @override
  Widget build(BuildContext context) {
    final stats = data?['spotify'] as Map?;
    final count = stats?['tracks'] ?? 0;
    return _Screen('Your music taste', ListView(
      padding: const EdgeInsets.all(gutter), children: [
        const Text('Optional preferences for your Daily Mixes and DJ. Choose favorites from your own library.'),
        const SizedBox(height: 16),
        if (data != null) ...[
          TextField(controller: artists, enabled: !busy, maxLines: 3,
            decoration: const InputDecoration(labelText: 'Favorite artists (one per line)')),
          const SizedBox(height: 12),
          TextField(controller: genres, enabled: !busy, maxLines: 2,
            decoration: const InputDecoration(labelText: 'Favorite genres (one per line)')),
          const SizedBox(height: 12),
          GlassAction.icon(onPressed: busy ? null : () => unawaited(_save()),
            icon: const Icon(Icons.check), label: const Text('Save favorites')),
          const SizedBox(height: 24),
          Text('Imported Spotify taste', style: context.display(23)),
          const SizedBox(height: 8),
          Text(count == 0 ? 'No imported taste yet.' : '$count preferences · ${stats?['matched']} matched · ${stats?['artists']} artists in your library'),
          const SizedBox(height: 8),
          const Text('Open your Yam server in a browser and select Music taste to import Spotify streaming history JSON. Imported taste also works in this app. No Spotify login or external connection is required.'),
          if (count != 0) TextButton(onPressed: busy ? null : () => unawaited(_save(remove: true)),
            child: const Text('Remove imported taste')),
          const Text('Apple Music import is not available yet. Use favorite artists and genres instead.'),
        ],
        if (busy) const LinearProgressIndicator(),
        if (error != null) ...[
          Text(error!),
          if (data == null) TextButton(onPressed: busy ? null : () => unawaited(_load()), child: const Text('Try again')),
        ],
      ],
    ));
  }
}
