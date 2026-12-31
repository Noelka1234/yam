part of 'shell.dart';

class _LyricsScreen extends StatefulWidget {
  const _LyricsScreen();
  @override
  State<_LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends State<_LyricsScreen> {
  Library? library;
  Object? identity;
  Song? song;
  TrackLyrics? lyrics;
  String? error;
  int revision = 0;
  bool loading = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context.library;
    if (library != next) {
      library?.player.removeListener(_changed);
      library = next;
      next.player.addListener(_changed);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _changed();
    });
  }

  void _changed() {
    if (!mounted) return;
    if (library?.connected != true) {
      if (identity != null) {
        revision++;
        setState(() { identity = null; song = null; lyrics = null; error = null; loading = false; });
      }
      return;
    }
    final model = library!, current = model.player.current;
    final next = (model.api, model.profile?.key, model.offline, current?.id);
    if (identity == next) return;
    identity = next;
    final request = ++revision;
    setState(() {
      song = current;
      lyrics = null;
      error = null;
      loading = current != null;
    });
    if (current != null) unawaited(_load(model, current, request));
  }

  Future<void> _load(Library model, Song current, int request) async {
    try {
      final result = await model.lyrics(current);
      if (mounted && request == revision) setState(() => lyrics = result);
    } catch (e) {
      if (mounted && request == revision) {
        setState(() => error = describeFailure(e));
      }
    } finally {
      if (mounted && request == revision) setState(() => loading = false);
    }
  }

  @override
  void dispose() {
    revision++;
    library?.player.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = context.library, view = lyrics, current = song;
    if (!model.connected) {
      return const _Screen('Lyrics', Notice('Signed out', 'Sign in to view local lyrics.'), player: false);
    }
    return _Screen(
      'Lyrics',
      Padding(
        padding: const EdgeInsets.all(gutter),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (current != null) ...[
              Text(
                current.title,
                style: context.display(29),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              Text(current.artist, style: context.note),
              const SizedBox(height: 18),
            ],
            if (loading)
              const LinearProgressIndicator()
            else if (error != null) ...[
              Text(error!, style: context.note),
              TextButton(
                onPressed: () {
                  identity = null;
                  _changed();
                },
                child: const Text('Try again'),
              ),
            ] else if (current == null)
              const Text('Choose a song first.')
            else if (view == null)
              Text(
                model.offline
                    ? 'Lyrics were not saved on this device. Reconnect and open Lyrics once.'
                    : 'No local lyrics for this song.',
              )
            else if (view.lines.isEmpty)
              const Text('No local lyrics for this song.')
            else if (!view.synced)
              Expanded(
                child: ListView(
                  children: [
                    Text('Unsynchronized lyrics', style: context.note),
                    const SizedBox(height: 12),
                    for (final line in view.lines)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(line.text, style: context.display(20)),
                      ),
                  ],
                ),
              )
            else
              Expanded(
                child: StreamBuilder<Duration>(
                  stream: model.player.positions,
                  initialData: model.player.position,
                  builder: (context, snapshot) {
                    final active = view.activeIndex(model.player.position);
                    final start = math.max(0, active - 1);
                    final end = math.min(
                      view.lines.length,
                      math.max(0, active) + 4,
                    );
                    return ListView(
                      key: ValueKey('lyrics-$active'),
                      children: [
                        for (int i = start; i < end; i++)
                          Semantics(
                            selected: active == i,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              child: Text(
                                view.lines[i].text.isEmpty
                                    ? '♪'
                                    : view.lines[i].text,
                                key: ValueKey('lyric-$i'),
                                style: context
                                    .display(active == i ? 30 : 22)
                                    .copyWith(
                                      color: active == i
                                          ? context.colors.onSurface
                                          : context.muted,
                                    ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
