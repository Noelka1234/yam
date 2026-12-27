part of 'shell.dart';

class _Replay extends StatefulWidget {
  const _Replay();
  @override
  State<_Replay> createState() => _ReplayState();
}

class _ReplayState extends State<_Replay> {
  int period = 7;
  Future<Json>? request;

  Future<Json> _fetch() async =>
      context.library.online.get('replay?days=$period');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    request ??= _fetch();
  }

  void select(int value) => setState(() {
    period = value;
    request = _fetch();
  });

  List<Json> items(Json data, String key) =>
      List<Json>.from(data[key] as List? ?? const []);

  String plays(dynamic value) => '$value ${value == 1 ? 'play' : 'plays'}';

  Widget section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Heading(title),
        ...children,
      ],
    ),
  );

  Widget metric(BuildContext context, String label, dynamic number) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
        child: Text('$number', style: context.display(34))),
      Text(label, style: context.note),
    ],
  );

  Widget song(BuildContext context, Json item, {bool forgotten = false}) {
    final library = context.library;
    final track = library.catalogue.songs[item['id']];
    final detail = forgotten ? "Last played ${item['lastPlayed']}" : plays(item['plays']);
    final available = track != null && (forgotten || item['available'] == true);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: gutter),
      title: Text(item['title'].toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        "${item['artist']} · $detail${available ? '' : ' · Unavailable'}",
        maxLines: 2,
      ),
      trailing: track == null || (!forgotten && item['available'] != true)
          ? null
          : IconButton(
              tooltip: 'Play ${item['title']}',
              onPressed: () => library.guard(() => library.player.start([track])),
              icon: const Icon(Icons.play_arrow),
            ),
    );
  }

  Widget rhythm(BuildContext context, List<Json> entries) {
    final maxPlays = entries.fold<int>(1, (m, d) => math.max(m, d['plays'] as int));
    return Padding(
      padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Recorded plays per UTC day. Today is partial.', style: context.note),
          const SizedBox(height: 15),
          SizedBox(
            height: 100,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final entry in entries)
                  Expanded(
                    child: Semantics(
                      label: "${entry['date']}: ${plays(entry['plays'])}",
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: FractionallySizedBox(
                          heightFactor: (entry['plays'] as int) / maxPlays,
                          alignment: Alignment.bottomCenter,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: context.colors.primary,
                              borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(),
          if (entries.isNotEmpty)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(entries.first['date'].toString(), style: context.note),
                Text(entries.last['date'].toString(), style: context.note),
              ],
            ),
        ],
      ),
    );
  }

  Widget report(BuildContext context, Json data) {
    final tracks = items(data, 'topTracks'), artists = items(data, 'topArtists');
    final genres = items(data, 'genres'), forgotten = items(data, 'rediscover');
    final library = context.library;
    final rediscovery = library.catalogue.resolve(forgotten.map((r) => r['id'] as int));
    final maxGenre = genres.fold<int>(1, (m, row) =>
      math.max(m, math.max(row['plays'] as int, row['previousPlays'] as int)));
    final change = (data['plays'] as int) - (data['previousPlays'] as int);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: gutter),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text("${data['from']} – ${data['through']} · UTC", style: context.note),
              const SizedBox(height: 18),
              Row(children: [
                Expanded(child: metric(context, 'Recorded plays', data['plays'])),
                Expanded(child: metric(context, 'Different tracks', data['uniqueTracks'])),
              ]),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(child: metric(context, 'Credited artists', data['uniqueArtists'])),
                Expanded(child: metric(context, 'Active days', data['activeDays'])),
              ]),
              const SizedBox(height: 14),
              Text("${change > 0 ? '+' : ''}$change plays vs ${data['previousFrom']} – ${data['previousThrough']}"),
              Text("${data['finished']} known completed · ${data['skipped']} known early skips · ${data['unknown']} unknown outcome",
                style: context.note),
            ],
          ),
        ),
        if (data['plays'] == 0)
          const Notice('No recorded plays yet', 'Play music while connected to Yam and return here for your actual listening activity.'),
        section('Listening rhythm', [rhythm(context, items(data, 'days'))]),
        section('Most played tracks', [
          if (tracks.isEmpty) const Notice('No recorded tracks', 'Try a longer date range.'),
          for (final item in tracks) song(context, item),
        ]),
        section('Most played artists', [
          if (artists.isEmpty) const Notice('No recorded artists', 'Try a longer date range.'),
          for (final item in artists)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: gutter),
              title: Text(item['name'].toString()),
              trailing: Text(plays(item['plays'])),
            ),
          if (artists.isNotEmpty)
            Padding(padding: const EdgeInsets.symmetric(horizontal: gutter),
              child: Text('Each credited collaborator receives a play.', style: context.note)),
        ]),
        section('Genre trends', [
          if (genres.isEmpty) const Notice('No genre activity', 'Genre trends will appear after recorded plays.'),
          for (final item in genres)
            Padding(
              padding: const EdgeInsets.fromLTRB(gutter, 5, gutter, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(item['name'].toString(), style: const TextStyle(fontWeight: FontWeight.w600)),
                Text("Current ${plays(item['plays'])} · previous ${plays(item['previousPlays'])}", style: context.note),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: (item['plays'] as int) / maxGenre, minHeight: 5),
                const SizedBox(height: 4),
                LinearProgressIndicator(value: (item['previousPlays'] as int) / maxGenre,
                  minHeight: 3, color: context.muted),
              ]),
            ),
        ]),
        section('Rediscover your library', [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: gutter),
            child: Text('Previously played songs outside this date range.', style: context.note),
          ),
          if (rediscovery.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(gutter, 8, gutter, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: GlassAction.icon(
                  onPressed: () => library.guard(() => library.player.start(rediscovery)),
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Play rediscovery'),
                ),
              ),
            ),
          if (forgotten.isEmpty)
            const Notice('No older songs yet', 'More listening history will make this report useful.'),
          for (final item in forgotten) song(context, item, forgotten: true),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 10, gutter, 24),
          child: Text('Private to your profile, computed on your server. Periods include today in UTC and compare with preceding calendar dates. Today is partial. Recorded play events include imported dated history, but are not minutes listened. Unrecorded offline listening and undated lifetime counts are excluded.',
            style: context.note),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => _Screen(
    'Yam Replay',
    ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Yam Replay', style: context.display(43)),
              Text('Look back on the music that found you.', style: context.note),
              const SizedBox(height: 14),
              Wrap(spacing: 8, children: [
                for (final value in [7, 30])
                  ChoiceChip(label: Text('Last $value days'), selected: period == value,
                    onSelected: (_) => select(value)),
                IconButton(tooltip: 'Refresh report', onPressed: () => select(period),
                  icon: const Icon(Icons.refresh)),
              ]),
            ],
          ),
        ),
        FutureBuilder<Json>(
          future: request,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError || !snapshot.hasData) {
              return Notice('Replay unavailable', 'Reconnect to an updated Yam server and try again.',
                action: TextButton(onPressed: () => select(period), child: const Text('Try again')));
            }
            return report(context, snapshot.data!);
          },
        ),
      ],
    ),
  );
}
