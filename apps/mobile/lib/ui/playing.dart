part of 'shell.dart';

// Track identity, not play/pause notifications, triggers this subtle fade.
class _SongSwap extends StatelessWidget {
  const _SongSwap(this.song, {required this.child});
  final Song song;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 320),
    switchInCurve: Curves.easeOutCubic,
    switchOutCurve: Curves.easeIn,
    transitionBuilder: (child, animation) =>
        FadeTransition(opacity: animation, child: SlideTransition(
          position: Tween(begin: const Offset(.035, 0), end: Offset.zero).animate(animation),
          child: child,
        )),
    layoutBuilder: (current, previous) => Stack(
      alignment: Alignment.centerLeft,
      children: [...previous, ?current],
    ),
    child: KeyedSubtree(key: ValueKey(song.id), child: child),
  );
}


// The transport floats above the docked navigation, never inside its panel.
class _FloatingMiniPlayer extends StatelessWidget {
  const _FloatingMiniPlayer({this.safe = true, this.overContent = false});
  final bool safe, overContent;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: context.library.player,
    builder: (context, _) {
      if (context.library.player.current == null) {
        return safe ? const SafeArea(top: false, child: SizedBox.shrink())
            : const SizedBox.shrink();
      }
      const mini = _MiniPlayer(safe: false);
      if (Theme.of(context).platform == TargetPlatform.iOS) {
        // A thin glass strip stays flush with the content edges, while only
        // the navigation capsule floats. The underlying artwork remains visible.
        return SafeArea(
          top: false,
          bottom: safe,
          child: GlassPanel(
            key: const ValueKey('floating-mini-player'),
            radius: 0,
            anchored: true,
            overContent: overContent,
            child: mini,
          ),
        );
      }
      return SafeArea(
        top: false,
        bottom: safe,
        child: Padding(
          key: const ValueKey('floating-mini-player'),
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
          child: context.glassEnabled
              ? const GlassPanel(radius: 24, child: mini)
              : Material(
                  color: context.colors.surface,
                  borderRadius: BorderRadius.circular(20),
                  clipBehavior: Clip.antiAlias,
                  child: mini,
                ),
        ),
      );
    },
  );
}

class _MiniPlayer extends StatelessWidget {
  const _MiniPlayer({this.safe = true});
  final bool safe;
  @override
  Widget build(BuildContext context) {
    final library = context.library;
    final player = library.player;
    return SafeArea(
      top: false,
      bottom: safe,
      child: ListenableBuilder(
        listenable: player,
        builder: (context, _) {
          final song = player.current;
          if (song == null) return const SizedBox.shrink();
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _Progress(player, compact: true),
              ListTile(
                onTap: () => context.open(const _NowPlaying()),
                contentPadding: const EdgeInsets.only(left: 16, right: 6),
                visualDensity: VisualDensity.compact,
                title: _SongSwap(
                  song,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ),
                subtitle: Text(
                  player.problem != null
                      ? 'Playback failed · Tap to retry'
                      : player.preparingConversion ? 'Preparing converted audio…' : song.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.note,
                ),
                leading: SizedBox.square(
                  dimension: 44,
                  child: _SongSwap(song, child: Cover(song, size: 44)),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _PlayButton(player),
                    IconButton(
                      tooltip: 'Next',
                      onPressed: player.skipToNext,
                      icon: const Icon(Icons.skip_next_rounded),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton(this.player, {this.large = false});
  final YamPlayer player;
  final bool large;
  @override
  Widget build(BuildContext context) {
    final glass = context.glassEnabled;
    final glassEffects = context.glassEffects;
    Widget button = IconButton(
      tooltip: player.playing ? 'Pause' : 'Play',
      iconSize: large ? 40 : 30,
      onPressed: () =>
          context.library.guard(player.playing ? player.pause : player.play),
      style: glass
          ? IconButton.styleFrom(
              backgroundColor: glassEffects ? Colors.transparent : context.glassControlFill,
              foregroundColor: context.glassControlForeground,
              fixedSize: Size.square(large ? 74 : 44),
            )
          : large ? IconButton.styleFrom(
              backgroundColor: context.colors.onSurface,
              foregroundColor: context.colors.surface,
              fixedSize: const Size(74, 74),
            ) : null,
      icon: Icon(
        player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
      ),
    );
    if (glass && large) {
      // Only the main action is a lens. The title, slider and secondary
      // controls sit directly on the artwork background.
      button = DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: glassEffects
              ? [BoxShadow(color: Colors.black.withValues(alpha: .24),
                  blurRadius: 16, offset: const Offset(0, 5))]
              : null,
        ),
        child: GlassPanel(radius: 99, control: true, child: button),
      );
    } else if (glass && Theme.of(context).platform == TargetPlatform.iOS) {
      // The anchored strip already supplies blur. Keep the small lens tint
      // separate from its highlight so light-mode icons retain contrast.
      button = GlassPanel(radius: 99, control: true, blur: false, child: button);
    } else if (glass) {
      final dark = context.colors.brightness == Brightness.dark;
      button = DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: context.glassControlFill,
          border: Border.all(color: glassEffects ? Colors.white.withValues(alpha: dark ? .64 : .92) : context.colors.outlineVariant),
          gradient: glassEffects ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Colors.white.withValues(alpha: dark ? .38 : .16), Colors.transparent, Colors.white.withValues(alpha: dark ? .09 : .06)]) : null,
          boxShadow: glassEffects ? [BoxShadow(color: Colors.black.withValues(alpha: .18), blurRadius: 10, offset: const Offset(0, 4))] : null,
        ), child: button,
      );
    }
    if (!player.busy) return button;
    return Stack(
      alignment: Alignment.center,
      children: [
        button,
        IgnorePointer(
          child: SizedBox.square(
            dimension: large ? 74 : 40,
            child: const CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      ],
    );
  }
}

class _Progress extends StatefulWidget {
  const _Progress(this.player, {super.key, this.compact = false});
  final YamPlayer player;
  final bool compact;
  @override
  State<_Progress> createState() => _ProgressState();
}

class _ProgressState extends State<_Progress> {
  double? drag;
  // Keep the native render clock at full resolution. Rebuild only the
  // progress UI at 10 Hz (4 Hz for the two-pixel mini-player line).
  late final stream = widget.player.positions.distinct((a, b) {
    final ms = widget.compact ? 250 : 100;
    return a.inMilliseconds ~/ ms == b.inMilliseconds ~/ ms;
  });
  @override
  Widget build(BuildContext context) {
    final player = widget.player;
    final duration = player.current?.duration ?? Duration.zero;
    return StreamBuilder<Duration>(
      stream: stream,
      builder: (context, snapshot) {
        final max = math.max(1, duration.inMilliseconds).toDouble();
        final value = (drag ?? player.position.inMilliseconds.toDouble()).clamp(
          0.0,
          max,
        );
        if (widget.compact) {
          return LinearProgressIndicator(
            value: value / max,
            minHeight: 2,
            backgroundColor: context.colors.outlineVariant,
            color: context.colors.primary,
            stopIndicatorColor: Colors.transparent,
          );
        }
        return Column(
          children: [
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
              ),
              child: Slider(
                value: value,
                max: max,
                semanticFormatterCallback: (n) =>
                    clock(Duration(milliseconds: n.round())),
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
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  clock(Duration(milliseconds: value.round())),
                  style: context.note,
                ),
                Text(clock(duration), style: context.note),
              ],
            ),
          ],
        );
      },
    );
  }
}

// Only the visual compositor animates; both images retain a fixed decode size.
// A real native join supplies the incoming identity, and a queue handoff is
// the only event that promotes it to the full-size current artwork.
class CrossfadeArtwork extends StatefulWidget {
  const CrossfadeArtwork(this.current, {this.incoming, required this.size, super.key});
  final Song current;
  final Song? incoming;
  final double size;
  @override
  State<CrossfadeArtwork> createState() => _CrossfadeArtworkState();
}

class _CrossfadeArtworkState extends State<CrossfadeArtwork> with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController(vsync: this,
      duration: const Duration(milliseconds: 320));
  Song? _from, _to;
  bool _finishing = false, _cancelling = false;
  bool get _reduced => MediaQuery.disableAnimationsOf(context);

  @override
  void initState() {
    super.initState();
    _motion.addStatusListener((status) {
      if (mounted && ((_finishing && status == AnimationStatus.completed) ||
          (_cancelling && status == AnimationStatus.dismissed))) {
        setState(() { _from = _to = null; _finishing = _cancelling = false; });
      }
    });
    if (widget.incoming != null) {
      _from = widget.current;
      _to = widget.incoming;
      _motion.value = 1; // Opening Now Playing midway through a blend.
    }
  }

  @override
  void didUpdateWidget(CrossfadeArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = widget.incoming;
    if (incoming != null && (_cancelling || _finishing ||
        _to?.id != incoming.id || _from?.id != widget.current.id)) {
      _from = widget.current;
      _to = incoming;
      _finishing = _cancelling = false;
      if (_reduced) { _motion.value = 1; } else { _motion.forward(from: 0); }
    } else if (_to != null && widget.current.id == _to!.id && !_finishing) {
      if (_reduced) { _from = _to = null; _cancelling = false; return; }
      _finishing = true;
      _cancelling = false;
      _motion.forward(from: 0);
    } else if (_to != null && widget.current.id != _from?.id && widget.current.id != _to?.id) {
      // An explicit skip to an unrelated track cancels an in-flight animation.
      _finishing = _cancelling = false;
      _from = _to = null;
      _motion.stop();
    } else if (incoming == null && _to != null && !_finishing && !_cancelling) {
      if (widget.current.id != _from?.id || _reduced) { _from = _to = null; return; }
      _cancelling = true;
      _motion.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size, from = _from, to = _to;
    if (from == null || to == null) {
      return _SongSwap(widget.current, child: Cover(widget.current, size: size));
    }
    final outgoing = RepaintBoundary(child: Cover(from, size: size));
    final incoming = RepaintBoundary(child: Cover(to, size: size));
    return SizedBox.square(dimension: size, child: ClipRect(child: AnimatedBuilder(
      animation: _motion,
      builder: (context, _) {
        final p = Curves.easeInOutCubic.transform(_motion.value);
        final left = _finishing ? -.25 - .75 * p : -.25 * p;
        final right = _finishing ? .25 * (1 - p) : 1 - .75 * p;
        final leftScale = _finishing ? .47 : 1 - .53 * p;
        final rightScale = _finishing ? .47 + .53 * p : .47;
        Widget tile(Widget child, double x, double scale, String key) => Transform.translate(
            offset: Offset(x * size, 0), child: Transform.scale(scale: scale,
                child: KeyedSubtree(key: ValueKey(key), child: child)));
        return Stack(alignment: Alignment.center, children: [
          tile(outgoing, left, leftScale, 'crossfade-outgoing-cover'),
          tile(incoming, right, rightScale, 'crossfade-incoming-cover'),
        ]);
      },
    )));
  }

  @override
  void dispose() { _motion.dispose(); super.dispose(); }
}

Future<void> _openPlayingArtist(BuildContext context, Song song) async {
  final artists = song.browseArtists.toSet().toList();
  if (artists.length == 1) { _artist(context, song, name: artists.first); return; }
  final chosen = await showModalBottomSheet<String>(context: context,
    useSafeArea: true, showDragHandle: true,
    builder: (sheetContext) => ListView(shrinkWrap: true, children: [
      for (final name in artists) ListTile(title: Text(name),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.pop(sheetContext, name)),
    ]));
  if (chosen != null && context.mounted) _artist(context, song, name: chosen);
}

class _NowPlaying extends StatelessWidget {
  const _NowPlaying();
  @override
  Widget build(BuildContext context) {
    final library = context.library;
    final player = library.player;
    return ListenableBuilder(
      listenable: Listenable.merge([player, player.crossfadeArtworkChanges]),
      builder: (context, _) {
        final song = player.current;
        if (song == null) {
          return const _Screen(
            'Now playing',
            Notice('The queue is empty', 'Choose a song in your library.'),
            player: false,
          );
        }
        final order = player.order;
        final liked = library.user.likes.contains(song.id);
        final repeat = order.repeat;
        final reasons = player.djReason(song.id);
        return ColoredBox(
          color: context.colors.surface,
          child: GlassBackdrop(
            child: Scaffold(
              backgroundColor: Colors.transparent,
              appBar: AppBar(
                backgroundColor: Colors.transparent,
                centerTitle: true,
                leading: IconButton(
                  tooltip: 'Minimize',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.keyboard_arrow_down, size: 30),
                ),
                title: Text('NOW PLAYING', style: context.label),
                actions: [
                  IconButton(
                    tooltip: 'Lyrics',
                    icon: const Icon(Icons.lyrics_outlined),
                    onPressed: () => context.open(const _LyricsScreen()),
                  ),
                  if (reasons.isNotEmpty)
                    IconButton(
                      tooltip: 'Why this song?',
                      icon: const Icon(Icons.info_outline),
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: const Text('Why this song?'),
                          content: SingleChildScrollView(
                            child: Text(reasons.join('\n\n')),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Close'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (_canEditTransition(player))
                    IconButton(
                      tooltip: 'Edit transition',
                      onPressed: () => _openTransitionEditor(context),
                      icon: const Icon(Icons.multiline_chart),
                    ),
                  IconButton(
                    tooltip: 'Song options',
                    onPressed: () => _options(context, song),
                    icon: const Icon(Icons.more_horiz),
                  ),
                ],
              ),
              body: SafeArea(
                  child: LayoutBuilder(
                    builder: (context, bounds) {
                      final wide =
                          bounds.maxWidth > 680 &&
                          bounds.maxWidth > bounds.maxHeight;
                      final size = wide
                          ? math.min(bounds.maxWidth * .4, bounds.maxHeight - 36)
                          : math.min(
                              458.0,
                              math.min(
                                bounds.maxWidth - 40,
                                math.max(
                                  142.0,
                                  math.min(
                                    bounds.maxHeight - 312,
                                    bounds.maxHeight * .55,
                                  ),
                                ),
                              ),
                            );
                      final artwork = CrossfadeArtwork(song,
                        incoming: player.crossfadeIncoming,
                        size: math.max(100, size),
                        key: const ValueKey('now-playing-artwork'),
                      );
                      final controls = Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: _SongSwap(
                                  song,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      InkWell(
                                        key: const ValueKey('now-playing-album-link'),
                                        borderRadius: BorderRadius.circular(6),
                                        onTap: () => _album(context, song),
                                        child: Text(song.title, style: context.display(28),
                                          maxLines: 2, overflow: TextOverflow.ellipsis),
                                      ),
                                      const SizedBox(height: 4),
                                      InkWell(
                                        key: const ValueKey('now-playing-artist-link'),
                                        borderRadius: BorderRadius.circular(6),
                                        onTap: () => _openPlayingArtist(context, song),
                                        child: Text(song.artist, style: context.note.copyWith(fontSize: 16),
                                          maxLines: 1, overflow: TextOverflow.ellipsis),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              if (!library.offline)
                                IconButton(
                                  tooltip: liked ? 'Unlike' : 'Like song',
                                  iconSize: 28,
                                  onPressed: () =>
                                      library.guard(() => library.like(song)),
                                  color: liked ? context.colors.primary : null,
                                  icon: Icon(
                                    liked ? Icons.favorite : Icons.favorite_outline,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 15),
                          if (player.preparingConversion)
                            Text('Preparing converted audio…', style: context.note),
                          if (player.problem != null)
                            Text(
                              player.problem!,
                              style: TextStyle(color: context.colors.error),
                            ),
                          _Progress(player, key: ValueKey(song.id)),
                          const SizedBox(height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              IconButton(
                                tooltip: 'Shuffle',
                                isSelected: order.shuffled,
                                onPressed: player.shuffle,
                                icon: Icon(
                                  Icons.shuffle,
                                  color: order.shuffled
                                      ? context.colors.primary
                                      : context.muted,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Previous',
                                iconSize: 34,
                                onPressed: player.skipToPrevious,
                                icon: const Icon(Icons.skip_previous_rounded),
                              ),
                              _PlayButton(player, large: true),
                              IconButton(
                                tooltip: 'Next',
                                iconSize: 34,
                                onPressed: player.skipToNext,
                                icon: const Icon(Icons.skip_next_rounded),
                              ),
                              IconButton(
                                tooltip: 'Repeat ${repeat.name}',
                                onPressed: player.repeat,
                                isSelected: repeat != Repeat.off,
                                icon: Icon(
                                  repeat == Repeat.one
                                      ? Icons.repeat_one
                                      : Icons.repeat,
                                  color: repeat != Repeat.off
                                      ? context.colors.primary
                                      : context.muted,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 22),
                          Row(
                            children: [
                              IconButton(
                                tooltip: 'Equalizer',
                                onPressed: library.offline
                                    ? null
                                    : () => context.open(const _Equalizer()),
                                icon: Icon(
                                  Icons.tune,
                                  color: library.user.eq.enabled
                                      ? context.colors.primary
                                      : null,
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  player.converted
                                      ? 'MP3 · 192 kbps'
                                      : library.has(song)
                                      ? 'Downloaded'
                                      : song.format.toUpperCase(),
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  style: context.note,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Play queue',
                                onPressed: () => context.open(const _QueuePage()),
                                icon: const Icon(Icons.queue_music),
                              ),
                            ],
                          ),
                        ],
                      );
                      final transport = KeyedSubtree(
                        key: const ValueKey('now-playing-transport'),
                        child: controls,
                      );
                      return SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                        child: Center(
                          child: wide
                              ? Row(
                                  children: [
                                    Expanded(child: Center(child: artwork)),
                                    const SizedBox(width: 32),
                                    Expanded(child: transport),
                                  ],
                                )
                              : ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: 520,
                                    minHeight: math.max(0.0, bounds.maxHeight - 24),
                                  ),
                                  // Let the cover occupy the remaining space above
                                  // the controls. Bias it down gently, instead of
                                  // creating a large empty gap between the two.
                                  child: IntrinsicHeight(
                                    child: Column(
                                      children: [
                                        Expanded(
                                          child: Align(
                                            alignment: const Alignment(0, .55),
                                            child: artwork,
                                          ),
                                        ),
                                        const SizedBox(height: 24),
                                        transport,
                                      ],
                                    ),
                                  ),
                                ),
                        ),
                      );
                    },
                  ),
                ),
            ),
          ),
        );
      },
    );
  }
}

class _QueuePage extends StatelessWidget {
  const _QueuePage();
  @override
  Widget build(BuildContext context) {
    final library = context.library, player = library.player;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final tracks = player.order.songs;
        if (tracks.isEmpty) {
          return const _Screen(
            'Play queue',
            Notice('The queue is empty', 'Choose a song from your library.'),
          );
        }
        return _Screen(
          'Play queue · ${tracks.length}',
          ReorderableListView.builder(
            buildDefaultDragHandles: false,
            itemCount: tracks.length,
            itemBuilder: (context, index) => KeyedSubtree(
              key: ValueKey((index, tracks[index].id)),
              child: _Track(tracks, index, queue: true),
            ),
            onReorderItem: player.move,
          ),
          player: false,
          actions: [
            if (_canEditTransition(player))
              TextButton(
                onPressed: () => _openTransitionEditor(context),
                child: const Text('Edit transition'),
              ),
            TextButton(
              onPressed: () async {
                if (await _confirm(
                  context,
                  'Clear queue?',
                  'This will stop playback.',
                  'Clear',
                )) {
                  await player.clear();
                  if (context.mounted) Navigator.pop(context);
                }
              },
              child: const Text('Clear'),
            ),
          ],
        );
      },
    );
  }
}
