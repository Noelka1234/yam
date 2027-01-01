part of 'shell.dart';

/// iPhone parity with the responsive Yam player. Navigation is in the top
/// menu; a real transport floats over the still-scrollable library.
class _IPhoneBrowserShell extends StatelessWidget {
  const _IPhoneBrowserShell({
    required this.tab,
    required this.searchField,
    required this.searchFocus,
    required this.selectTab,
    required this.onSearch,
  });
  final int tab;
  final TextEditingController searchField;
  final FocusNode searchFocus;
  final ValueChanged<int> selectTab;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final library = context.library;
    final player = library.player;
    final dark = context.colors.brightness == Brightness.dark;
    return PopScope(
      canPop: tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && tab != 0) selectTab(0);
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        child: Scaffold(
          backgroundColor: dark
              ? const Color(0xff141719)
              : context.colors.surface,
          body: SafeArea(
            bottom: false,
            child: GlassBackdrop(
              browserMobile: true,
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final bottom = MediaQuery.paddingOf(context).bottom;
                  return ListenableBuilder(
                    listenable: player,
                    builder: (context, _) {
                      final visible = player.current != null;
                      // The browser-sized transport occupies about 136 logical
                      // points. Increase clearance when accessibility text grows.
                      final scale =
                          MediaQuery.textScalerOf(context).scale(14) / 14;
                      final clearance = visible
                          ? 180.0 + math.max(0.0, scale - 1) * 55 + bottom
                          : bottom;
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          Column(
                            children: [
                              _header(context),
                              if (library.remotePresence != null)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 4,
                                  ),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      library.remotePresence!,
                                      key: const ValueKey('remote-presence'),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: context.note,
                                    ),
                                  ),
                                ),
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 16),
                                child: Divider(height: 1),
                              ),
                              Expanded(
                                child: RefreshIndicator(
                                  color: context.colors.primary,
                                  onRefresh: () =>
                                      library.guard(library.refresh),
                                  child: KeyedSubtree(
                                    key: ValueKey(tab),
                                    child: tab == 0
                                        ? _IPhoneBrowserHome(
                                            bottomInset: clearance,
                                          )
                                        : Padding(
                                            padding: EdgeInsets.only(
                                              bottom: clearance,
                                            ),
                                            child: switch (tab) {
                                              1 => const _Mixes(),
                                              2 => _Search(
                                                externalTerm: searchField.text
                                                    .trim(),
                                              ),
                                              _ => const _LibraryPage(),
                                            },
                                          ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (visible)
                            Positioned(
                              left: 8,
                              right: 8,
                              bottom: bottom + 8,
                              child: _IPhoneBrowserPlayer(player: player),
                            ),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final library = context.library;
    final roundColor = context.colors.primary;
    Widget round(String tooltip, Widget icon, VoidCallback? onPressed) =>
        IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          style: IconButton.styleFrom(
            backgroundColor: roundColor,
            foregroundColor: context.colors.onPrimary,
            minimumSize: const Size.square(40),
            fixedSize: const Size.square(40),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
          icon: icon,
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
      child: Row(
        children: [
          PopupMenuButton<int>(
            key: const ValueKey('ios-menu'),
            tooltip: 'Open navigation',
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.menu, size: 23),
            onSelected: (index) {
              if (index <= 3) {
                selectTab(index);
              } else if (index == 4) {
                context.open(const _Replay());
              } else if (index == 5) {
                context.open(const _Downloads());
              } else if (index == 6) {
                library.guard(library.refresh);
              }
            },
            itemBuilder: (_) => [
              for (final (index, label, icon) in [
                (0, 'Home', Icons.home_outlined),
                (1, 'Mixes', Icons.album_outlined),
                (3, 'Library', Icons.library_music_outlined),
                (4, 'Yam Replay', Icons.insights),
                (5, 'Downloads', Icons.download_done_outlined),
                if (library.offline) (6, 'Reconnect', Icons.cloud_off_outlined),
              ])
                PopupMenuItem(
                  value: index,
                  key: ValueKey('nav-$index'),
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        size: 20,
                        color: index == tab
                            ? context.colors.primary
                            : context.colors.onSurface,
                      ),
                      const SizedBox(width: 12),
                      Text(
                        label,
                        style: TextStyle(
                          fontWeight: index == tab
                              ? FontWeight.w700
                              : FontWeight.w400,
                          color: index == tab
                              ? context.colors.primary
                              : context.colors.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(width: 4),
          Expanded(
            child: TextField(
              key: const ValueKey('ios-search-field'),
              controller: searchField,
              focusNode: searchFocus,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              style: const TextStyle(fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Search library',
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 22),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 34,
                  minHeight: 44,
                ),
                suffixIconConstraints: const BoxConstraints(
                  minWidth: 32,
                  minHeight: 44,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 8,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(26),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(26),
                  borderSide: BorderSide(color: context.colors.outlineVariant),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(26),
                  borderSide: BorderSide(color: context.colors.primary),
                ),
                suffixIcon: searchField.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        padding: EdgeInsets.zero,
                        onPressed: () {
                          searchField.clear();
                          onSearch();
                        },
                        icon: const Icon(Icons.close, size: 18),
                      ),
              ),
              onTap: onSearch,
              onChanged: (_) => onSearch(),
            ),
          ),
          const SizedBox(width: 6),
          round(
            'New playlist',
            const Icon(Icons.add, size: 25),
            library.offline ? null : () => _playlistForm(context),
          ),
          round(
            'Settings',
            Text(
              library.user.name.characters.first.toUpperCase(),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 16,
                color: context.colors.onPrimary,
              ),
            ),
            () => context.open(const _Settings()),
          ),
        ],
      ),
    );
  }
}

class _IPhoneBrowserHome extends StatefulWidget {
  const _IPhoneBrowserHome({required this.bottomInset});
  final double bottomInset;
  @override
  State<_IPhoneBrowserHome> createState() => _IPhoneBrowserHomeState();
}

class _IPhoneBrowserHomeState extends State<_IPhoneBrowserHome> {
  int selected = 0;
  @override
  Widget build(BuildContext context) {
    final library = context.library, catalogue = library.catalogue;
    final options = library.daily.isEmpty ? library.personal : library.daily;
    final index = options.isEmpty ? 0 : selected % options.length;
    final mix = options.isEmpty ? null : options[index];
    final picks = catalogue.resolve(mix?.tracks ?? []);
    final recent = catalogue.resolve(library.user.history.toSet().take(6));
    final tracks = recent.isEmpty
        ? catalogue.songs.values.take(6).toList()
        : recent;
    final albums = catalogue.albums.values.take(14).toList();
    const albumSize = 148.0;
    return ListView(
      key: const PageStorageKey('home'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(bottom: widget.bottomInset + 24),
      children: [
        if (library.offline)
          _offline(context)
        else if (mix != null && picks.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 40, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LayoutBuilder(
                  builder: (context, bounds) {
                    final sleeveWidth = bounds.maxWidth * .32;
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                mix.title,
                                style: context.display(
                                  (MediaQuery.sizeOf(context).width * .085)
                                      .clamp(29, 42)
                                      .toDouble(),
                                ),
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 14),
                              Text(
                                _artists(picks),
                                style: context.note,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 17),
                              Wrap(
                                spacing: 5,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  GlassAction.icon(
                                    onPressed: () => library.guard(
                                      () => library.player.start(
                                        picks,
                                        0,
                                        'mix:${mix.title}',
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.play_arrow,
                                      size: 18,
                                    ),
                                    label: const Text('Play mix'),
                                  ),
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                      ),
                                      foregroundColor: context.colors.onSurface,
                                    ),
                                    onPressed: () => context.open(
                                      _Collection(
                                        mix.title,
                                        picks,
                                        mixKey: 'mix:${mix.title}',
                                        subtitle: _mixNote(mix, picks),
                                        reasons: mix.reasons,
                                      ),
                                    ),
                                    label: const Text('Track list'),
                                    icon: const Icon(
                                      Icons.arrow_forward,
                                      size: 17,
                                    ),
                                    iconAlignment: IconAlignment.end,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        SizedBox(
                          width: sleeveWidth,
                          height: sleeveWidth * 1.41,
                          child: CustomPaint(
                            key: const ValueKey('ios-browser-sleeve'),
                            painter: _BrowserSleevePainter(index),
                          ),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 28),
                const Divider(height: 1),
                if (options.length > 1)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final (i, option) in options.indexed)
                          Padding(
                            padding: const EdgeInsets.only(right: 18),
                            child: Semantics(
                              selected: index == i,
                              button: true,
                              label: option.title,
                              child: InkWell(
                                onTap: () => setState(() => selected = i),
                                child: Container(
                                  height: 48,
                                  alignment: Alignment.centerLeft,
                                  decoration: BoxDecoration(
                                    border: Border(
                                      bottom: BorderSide(
                                        width: 2,
                                        color: index == i
                                            ? context.colors.primary
                                            : Colors.transparent,
                                      ),
                                    ),
                                  ),
                                  child: Text(
                                    '${(i + 1).toString().padLeft(2, '0')}  ${option.tracks.isEmpty ? option.title : catalogue.songs[option.tracks.first]?.artist ?? option.title}',
                                    style: TextStyle(
                                      color: context.colors.onSurface,
                                      fontSize: 12,
                                      fontWeight: index == i
                                          ? FontWeight.w700
                                          : FontWeight.w400,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                const Divider(height: 1),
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
        if (albums.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 28, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    library.offline ? 'Downloaded albums' : 'Recently added',
                    style: context.display(24),
                    maxLines: 2,
                  ),
                ),
                IconButton(
                  tooltip: 'Shuffle library',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 44,
                  ),
                  onPressed: () => library.guard(
                    () => library.player.start(
                      catalogue.songs.values.toList()..shuffle(),
                    ),
                  ),
                  icon: const Icon(Icons.shuffle, size: 21),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    foregroundColor: context.colors.onSurface,
                  ),
                  onPressed: () => context.open(const _Albums()),
                  label: const Text('All albums'),
                  icon: const Icon(Icons.arrow_forward, size: 17),
                  iconAlignment: IconAlignment.end,
                ),
              ],
            ),
          ),
          SizedBox(
            height: albumSize + 62,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: albums.length,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, i) => KeyedSubtree(
                key: ValueKey('home-album-$i'),
                child: _AlbumTile(
                  albums[i].firstWhere(
                    (s) => s.art != null,
                    orElse: () => albums[i].first,
                  ),
                  albumSize,
                ),
              ),
            ),
          ),
          Heading(
            library.offline
                ? 'On this device'
                : recent.isEmpty
                ? 'Songs'
                : 'Recently played',
          ),
          for (final (i, _) in tracks.indexed) _Track(tracks, i),
        ],
        if (!library.offline)
          _line(
            context,
            Icons.insights,
            'Yam Replay',
            () => context.open(const _Replay()),
            subtitle: 'Your last 7 or 30 listening days',
          ),
      ],
    );
  }
}

class _IPhoneBrowserPlayer extends StatelessWidget {
  const _IPhoneBrowserPlayer({required this.player});
  final YamPlayer player;

  @override
  Widget build(BuildContext context) {
    final library = context.library;
    final song = player.current!;
    final liked = library.user.likes.contains(song.id);
    final order = player.order;
    final dark = context.colors.brightness == Brightness.dark;
    final effects = context.glassEffects;
    final foreground = context.colors.onSurface;
    Widget control(
      String tooltip,
      IconData icon,
      VoidCallback? action, {
      bool selected = false,
      double size = 44,
      bool primary = false,
    }) {
      final color = selected ? context.colors.primary : foreground;
      return DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: effects
                ? Colors.white.withValues(alpha: primary ? .55 : .25)
                : context.colors.outlineVariant,
          ),
          color: effects
              ? color.withValues(alpha: primary ? .12 : .035)
              : context.colors.surface,
          gradient: effects && primary
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white.withValues(alpha: .25),
                    Colors.transparent,
                  ],
                )
              : null,
        ),
        child: IconButton(
          tooltip: tooltip,
          onPressed: action,
          constraints: BoxConstraints.tightFor(width: size, height: size),
          padding: EdgeInsets.zero,
          color: color,
          icon: Icon(icon, size: primary ? 30 : 23),
        ),
      );
    }

    final transport = Material(
      color: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                InkWell(
                  onTap: () => context.open(const _NowPlaying()),
                  borderRadius: BorderRadius.circular(8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Cover(song, size: 44),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    onTap: () => context.open(const _NowPlaying()),
                    child: _SongSwap(
                      song,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: foreground,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            player.problem != null
                                ? 'Playback failed · Tap to retry'
                                : player.preparingConversion
                                ? 'Preparing converted audio…'
                                : song.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: foreground),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (!library.offline)
                  IconButton(
                    tooltip: liked ? 'Unlike' : 'Like song',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 42,
                      height: 44,
                    ),
                    onPressed: () => library.guard(() => library.like(song)),
                    color: liked ? context.colors.primary : foreground,
                    icon: Icon(
                      liked ? Icons.favorite : Icons.favorite_outline,
                      size: 24,
                    ),
                  ),
                control(
                  'Equalizer',
                  Icons.tune,
                  library.offline
                      ? null
                      : () => context.open(const _Equalizer()),
                  selected: library.user.eq.enabled,
                  size: 42,
                ),
                const SizedBox(width: 4),
                Tooltip(
                  message: 'Play queue',
                  child: Semantics(
                    button: true,
                    label: 'Play queue · ${order.songs.length}',
                    child: InkWell(
                      key: const ValueKey('ios-queue-count'),
                      onTap: () => context.open(const _QueuePage()),
                      borderRadius: BorderRadius.circular(30),
                      child: Container(
                        height: 44,
                        constraints: const BoxConstraints(minWidth: 45),
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(30),
                          border: Border.all(
                            color: context.colors.outlineVariant,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.queue_music,
                              size: 21,
                              color: foreground,
                            ),
                            Text(
                              '${order.songs.length}',
                              style: TextStyle(color: foreground, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                control(
                  'Shuffle',
                  Icons.shuffle,
                  player.shuffle,
                  selected: order.shuffled,
                ),
                control(
                  'Previous',
                  Icons.skip_previous_rounded,
                  player.skipToPrevious,
                ),
                control(
                  player.playing ? 'Pause' : 'Play',
                  player.playing
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  () => library.guard(
                    player.playing ? player.pause : player.play,
                  ),
                  size: 48,
                  primary: true,
                ),
                control('Next', Icons.skip_next_rounded, player.skipToNext),
                control(
                  'Repeat ${order.repeat.name}',
                  order.repeat == Repeat.one ? Icons.repeat_one : Icons.repeat,
                  player.repeat,
                  selected: order.repeat != Repeat.off,
                ),
              ],
            ),
            _IPhoneBrowserTimeline(player, key: ValueKey(song.id)),
          ],
        ),
      ),
    );
    final panel = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        color: effects
            ? context.colors.surface.withValues(alpha: dark ? .42 : .82)
            : context.colors.surface,
        border: Border.all(
          color: effects
              ? Colors.white.withValues(alpha: .50)
              : context.colors.outlineVariant,
          width: 1.3,
        ),
        gradient: effects
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white.withValues(alpha: .13),
                  Colors.transparent,
                  Colors.white.withValues(alpha: .035),
                ],
              )
            : null,
      ),
      child: transport,
    );
    return ClipRRect(
      key: const ValueKey('floating-mini-player'),
      borderRadius: BorderRadius.circular(26),
      child: effects
          ? BackdropFilter(
              key: const ValueKey('ios-home-glass-underlay'),
              filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
              child: panel,
            )
          : panel,
    );
  }
}

class _IPhoneBrowserTimeline extends StatefulWidget {
  const _IPhoneBrowserTimeline(this.player, {super.key});
  final YamPlayer player;
  @override
  State<_IPhoneBrowserTimeline> createState() => _IPhoneBrowserTimelineState();
}

class _IPhoneBrowserTimelineState extends State<_IPhoneBrowserTimeline> {
  double? drag;
  late final stream = widget.player.positions.distinct(
    (a, b) => a.inMilliseconds ~/ 100 == b.inMilliseconds ~/ 100,
  );
  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    final duration = player.current?.duration ?? Duration.zero;
    return StreamBuilder<Duration>(
      stream: stream,
      builder: (context, _) {
        final max = math.max(1, duration.inMilliseconds).toDouble();
        final value = (drag ?? player.position.inMilliseconds.toDouble()).clamp(
          0.0,
          max,
        );
        final style = TextStyle(fontSize: 12, color: context.colors.onSurface);
        return Row(
          children: [
            Text(clock(Duration(milliseconds: value.round())), style: style),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  activeTrackColor: context.colors.onSurface,
                  inactiveTrackColor: context.colors.onSurface.withValues(
                    alpha: .30,
                  ),
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 7,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 12,
                  ),
                ),
                child: Slider(
                  key: const ValueKey('ios-transport-seek'),
                  value: value,
                  max: max,
                  semanticFormatterCallback: (v) =>
                      clock(Duration(milliseconds: v.round())),
                  onChanged: (v) => setState(() => drag = v),
                  onChangeEnd: (v) {
                    setState(() => drag = null);
                    unawaited(
                      context.library.guard(
                        () => player.seek(Duration(milliseconds: v.round())),
                      ),
                    );
                  },
                ),
              ),
            ),
            Text(clock(duration), style: style),
          ],
        );
      },
    );
  }
}

/// The responsive browser's own printed sleeve vectors, drawn locally in
/// Flutter with the same 600×360 source aspect and center crop. No external
/// artwork or music is fetched.
class _BrowserSleevePainter extends CustomPainter {
  const _BrowserSleevePainter(this.seed);
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    const paper = Color(0xfff8f7f4),
        ink = Color(0xff141413),
        red = Color(0xffed4925);
    canvas.clipRect(Offset.zero & size);
    final scale = math.max(size.width / 600, size.height / 360);
    canvas.translate(
      (size.width - 600 * scale) / 2,
      (size.height - 360 * scale) / 2,
    );
    canvas.scale(scale);
    final paint = Paint()..isAntiAlias = true;
    void background(Color color) => canvas.drawRect(
      const Rect.fromLTWH(0, 0, 600, 360),
      paint..color = color,
    );
    void disc(Offset center, double radius, Color ring, Color body) {
      canvas.drawCircle(
        center,
        radius,
        paint
          ..style = PaintingStyle.fill
          ..color = body,
      );
      for (var i = 0; i < 29; i++) {
        canvas.drawCircle(
          center,
          radius * (.39 + i * .02),
          paint
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = ring.withValues(alpha: i % 7 == 0 ? .85 : .22),
        );
      }
      canvas.drawCircle(
        center,
        radius * .32,
        paint
          ..style = PaintingStyle.fill
          ..color = ring,
      );
      canvas.drawCircle(center, 6, paint..color = body);
    }

    switch (seed % 3) {
      case 0:
        background(red);
        disc(const Offset(438, 166), 224, paper, ink);
        canvas.drawPath(
          Path()
            ..moveTo(0, 0)
            ..lineTo(323, 0)
            ..lineTo(126, 360)
            ..lineTo(0, 360)
            ..close(),
          paint..color = paper,
        );
        for (var i = 0; i < 13; i++) {
          final x = 36.0 + i * 22;
          canvas.drawLine(
            Offset(x, 0),
            Offset(x - 197, 360),
            paint
              ..color = ink
              ..strokeWidth = 2 + i * .9,
          );
        }
      case 1:
        background(ink);
        disc(const Offset(155, 215), 214, ink, red);
        disc(const Offset(470, 90), 183, ink, paper);
      case 2:
        background(paper);
        for (var i = 0; i < 11; i++) {
          canvas.save();
          canvas.translate(36.0 + i * 54, 180);
          canvas.rotate(22 * math.pi / 180);
          final ellipse = Rect.fromCenter(
            center: Offset.zero,
            width: 112,
            height: 430,
          );
          canvas.drawOval(
            ellipse,
            paint
              ..style = PaintingStyle.fill
              ..color = i < 7 ? ink : red,
          );
          canvas.drawOval(
            ellipse,
            paint
              ..style = PaintingStyle.stroke
              ..color = paper
              ..strokeWidth = 3,
          );
          paint.style = PaintingStyle.fill;
          canvas.restore();
        }
    }
  }

  @override
  bool shouldRepaint(_BrowserSleevePainter oldDelegate) =>
      seed != oldDelegate.seed;
}
