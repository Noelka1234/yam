part of 'shell.dart';

class _Settings extends StatelessWidget {
  const _Settings();
  @override
  Widget build(BuildContext context) {
    if (Theme.of(context).platform == TargetPlatform.iOS) {
      return const _IosSettings();
    }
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
              () => _sendPlayback(context, library),
            ),
            _line(
              context,
              Icons.play_circle_outline,
              'Resume here',
              () => _resumePlayback(context, library),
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
                () => _scanLibrary(library),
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
          _line(context, Icons.logout, 'Sign out or change server',
              () => _signOut(context, library)),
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


Future<void> _sendPlayback(BuildContext context, Library library) async {
  if (library.player.current == null) {
    library.show('Choose a song first.');
    return;
  }
  if (await _confirm(context, 'Send playback to another device?',
      'Playback pauses here. Your queue and exact position replace any pending transfer for your profile and stay ready for 24 hours.',
      'Pause and send')) {
    await library.guard(library.player.sendHandoff);
  }
}

Future<void> _resumePlayback(BuildContext context, Library library) => library.guard(() async {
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
});

Future<void> _scanLibrary(Library library) => library.guard(() async {
  await library.online.send('scan');
  library.show('Scanning music folders…');
});

Future<void> _signOut(BuildContext context, Library library) async {
  if (await _confirm(context, 'Sign out?',
      'This stops playback and removes this profile’s downloads from the device.', 'Sign out')) {
    await library.guard(library.logout);
  }
}

/// iPhone groups settings in small native-style sections rather than one
/// long screen of oversized headings and chips. One soft glass surface per
/// group lets the already softened artwork tint the page; no per-row blur.
class _IosSettingsSection extends StatelessWidget {
  const _IosSettingsSection(this.title, this.rows, {this.footer});
  final String? title, footer;
  final List<Widget> rows;
  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = colors.brightness == Brightness.dark;
    final glass = context.glassEffects;
    final plain = Color.alphaBlend(
      (dark ? Colors.white : Colors.black).withValues(alpha: .055), colors.surface,
    );
    return cupertino.CupertinoListSection.insetGrouped(
      key: ValueKey('ios-settings-group-${title ?? 'profile'}'),
      header: title == null ? null : Text(title!, style: TextStyle(
        fontSize: 13, fontWeight: FontWeight.w600, color: colors.onSurfaceVariant,
      )),
      footer: footer == null ? null : Text(footer!, style: context.note.copyWith(fontSize: 12)),
      margin: const EdgeInsets.fromLTRB(16, 5, 16, 17),
      backgroundColor: Colors.transparent,
      hasLeading: false,
      dividerMargin: 14,
      separatorColor: colors.outlineVariant.withValues(alpha: glass ? .65 : 1),
      decoration: BoxDecoration(
        color: glass ? colors.surface.withValues(alpha: dark ? .26 : .40) : plain,
        gradient: glass ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [Colors.white.withValues(alpha: dark ? .12 : .24), Colors.transparent],
        ) : null,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: glass ? Colors.white.withValues(alpha: dark ? .16 : .52)
            : colors.outlineVariant),
      ),
      children: rows,
    );
  }
}

Widget _iosSettingsRow(BuildContext context, String title, {
  IconData? icon, String? subtitle, String? detail, VoidCallback? onTap,
  Widget? trailing, bool? selected,
}) {
  final colors = context.colors;
  final row = cupertino.CupertinoListTile.notched(
    title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: colors.onSurface)),
    subtitle: subtitle == null ? null : Text(subtitle, maxLines: 3,
      overflow: TextOverflow.ellipsis, style: context.note.copyWith(fontSize: 13)),
    leading: icon == null ? null : Icon(icon, size: 21, color: colors.onSurfaceVariant),
    leadingSize: 26,
    leadingToTitle: 10,
    additionalInfo: detail == null ? null : ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 105),
      child: Text(detail, maxLines: 2, textAlign: TextAlign.end,
        overflow: TextOverflow.ellipsis, style: context.note.copyWith(fontSize: 13)),
    ),
    trailing: trailing ?? (selected == true ? Icon(Icons.check_rounded, color: colors.primary, size: 21)
        : onTap != null ? Icon(Icons.chevron_right, color: colors.onSurfaceVariant, size: 20) : null),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
    backgroundColorActivated: colors.primary.withValues(alpha: .12),
    onTap: onTap,
  );
  return selected == null ? row : Semantics(selected: selected, inMutuallyExclusiveGroup: true, child: row);
}

Widget _iosToggle(BuildContext context, String label, String description, bool value,
    ValueChanged<bool> changed, {required IconData icon}) => MergeSemantics(
      child: _iosSettingsRow(context, label, subtitle: description, icon: icon,
        onTap: () => changed(!value),
        trailing: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 52),
          child: Center(widthFactor: 1, heightFactor: 1, child: cupertino.CupertinoSwitch(
            value: value, onChanged: changed, activeTrackColor: context.colors.primary,
            thumbColor: context.colors.onPrimary,
            inactiveThumbColor: Colors.white,
          )),
        ),
      ),
    );

class _IosSettings extends StatelessWidget {
  const _IosSettings();
  @override
  Widget build(BuildContext context) {
    final library = context.library, user = library.user;
    final scan = library.scan;
    final analysis = scan?['analysis'];
    final done = analysis?['done'] ?? 0, total = analysis?['total'] ?? 0;
    final failed = analysis?['failed'] ?? 0;
    final theme = library.previewTheme ?? user.theme;
    final themeName = glassModes.containsKey(theme) ? 'Transparent · ${glassModes[theme]}'
        : theme.isEmpty ? 'Transparent' : theme[0].toUpperCase() + theme.substring(1);
    return _Screen('Settings', ListView(
      key: const ValueKey('ios-settings-list'),
      padding: const EdgeInsets.only(top: 10, bottom: 24),
      children: [
        _IosSettingsSection(null, [
          cupertino.CupertinoListTile.notched(
            leading: CircleAvatar(radius: 22, backgroundColor: context.colors.primary,
              foregroundColor: context.colors.onPrimary,
              child: Text(user.name.characters.first.toUpperCase(),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
            leadingSize: 44,
            title: Text(user.name, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700,
              color: context.colors.onSurface), maxLines: 2),
            subtitle: Text('${library.server}${library.offline ? ' · Offline' : ''}',
              maxLines: 2, overflow: TextOverflow.ellipsis, style: context.note.copyWith(fontSize: 13)),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
        ]),
        _IosSettingsSection('Playback', [
          if (library.player.supportsGapless)
            ListenableBuilder(listenable: library.player, builder: (context, _) => _iosToggle(
              context, 'Gapless playback', 'Join prepared files without overlap. Fades are set inside each mix or playlist.',
              library.player.gapless, (value) => library.guard(() => library.setGapless(value)), icon: Icons.skip_next_rounded,
            )),
          ListenableBuilder(listenable: library.player, builder: (context, _) => _iosToggle(
            context, 'Autoplay', 'Play similar songs from your library when a queue ends.',
            library.player.autoplay, (value) => library.guard(() => library.setAutoplay(value)), icon: Icons.autorenew,
          )),
          if (!library.offline)
            _iosSettingsRow(context, 'Equalizer', icon: Icons.tune,
              subtitle: user.eq.enabled ? 'On · MP3 at 192 kbps' : 'Off · Original audio',
              onTap: () => context.open(const _Equalizer())),
        ]),
        if (!library.offline) ...[
          _IosSettingsSection('Personalize', [
            _iosSettingsRow(context, 'Appearance', icon: Icons.palette_outlined,
              subtitle: themeName, onTap: () => context.open(const _IosAppearance())),
            _iosSettingsRow(context, 'Music taste', icon: Icons.tune,
              subtitle: 'Customize DJ and Daily Mixes', onTap: () => context.open(const _TasteProfile())),
          ]),
          _IosSettingsSection('Playback devices', [
            _iosSettingsRow(context, 'Send to another device', icon: Icons.devices,
              onTap: () => _sendPlayback(context, library)),
            _iosSettingsRow(context, 'Resume here', icon: Icons.play_circle_outline,
              onTap: () => _resumePlayback(context, library)),
          ]),
        ],
        _IosSettingsSection('Library', [
          if (!library.offline) ...[
            _iosSettingsRow(context, '${library.catalogue.songs.length} songs · ${library.catalogue.albums.length} albums',
              icon: Icons.library_music_outlined,
              subtitle: total > 0 ? '${done - failed} of $total analyzed${failed > 0 ? ' · $failed failed' : ''}' : null),
            if (total > 0 && done < total)
              Padding(padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
                child: LinearProgressIndicator(value: done / total)),
            if (scan?['unavailable'] != null && scan!['unavailable'] > 0)
              _iosSettingsRow(context, '${scan['unavailable']} unavailable',
                subtitle: 'Check your music mount.', icon: Icons.warning_amber_outlined),
            if (user.admin) _iosSettingsRow(context, 'Scan library', icon: Icons.refresh,
              onTap: () => _scanLibrary(library)),
          ] else _iosSettingsRow(context, 'Reconnect', icon: Icons.wifi,
            onTap: () => library.guard(library.reconnect)),
          _iosSettingsRow(context, 'Downloads', icon: Icons.download_done_outlined,
            detail: '${library.saved.length}', onTap: () => context.open(const _Downloads())),
        ]),
        _IosSettingsSection('Account & about', [
          _iosSettingsRow(context, 'Sign out or change server', icon: Icons.logout,
            onTap: () => _signOut(context, library)),
          _iosSettingsRow(context, 'Open-source licenses', icon: Icons.info_outline,
            onTap: () => showLicensePage(context: context, applicationName: 'Yam')),
        ], footer: 'Manage profiles, passwords and web customizations in Yam’s browser settings.'),
      ],
    ), centerTitle: true);
  }
}

class _IosAppearance extends StatelessWidget {
  const _IosAppearance();
  @override
  Widget build(BuildContext context) {
    final library = context.library;
    final theme = library.previewTheme ?? library.user.theme;
    final glass = glassModes.containsKey(theme);
    Widget choice(String label, String value, bool selected) => _iosSettingsRow(context, label,
      selected: selected,
      // The unselected row is not a new route; show a stable blank check area.
      trailing: selected ? Icon(Icons.check_rounded, color: context.colors.primary, size: 21)
          : const SizedBox(width: 21),
      onTap: () => library.guard(() => library.setTheme(value)),
    );
    return _Screen('Appearance', ListView(
      key: const ValueKey('ios-appearance-list'),
      padding: const EdgeInsets.only(top: 10, bottom: 24),
      children: [
        _IosSettingsSection('Theme', [
          choice('Transparent', glass ? theme : 'glass', glass),
          for (final name in ['paper', 'ember', 'lagoon'])
            choice(name[0].toUpperCase() + name.substring(1), name, theme == name),
        ]),
        if (glass) _IosSettingsSection('Transparent mode', [
          for (final entry in glassModes.entries) choice(entry.value, entry.key, theme == entry.key),
        ], footer: 'Artwork lights the background; glass becomes solid when high contrast or reduced motion is enabled.'),
        _IosSettingsSection(null, [
          _iosSettingsRow(context, 'Reset to Transparent', icon: Icons.restart_alt,
            onTap: () => library.guard(() => library.setTheme('glass'))),
        ]),
        if (library.savingAppearance) Padding(padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text('Saving appearance…', style: context.note)),
      ],
    ), centerTitle: true);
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
