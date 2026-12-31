part of 'shell.dart';

class _TimedMix extends StatefulWidget {
  const _TimedMix();
  @override
  State<_TimedMix> createState() => _TimedMixState();
}

class _TimedMixState extends State<_TimedMix> {
  final minutes = TextEditingController(text: '30');
  final name = TextEditingController();
  String mood = 'auto';
  TimedMixPlan? plan;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    minutes.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> preview() async {
    if (busy) return;
    final count = int.tryParse(minutes.text.trim());
    if (count == null || count < 1 || count > 120) {
      setState(() => error = 'Choose 1 to 120 whole minutes.');
      return;
    }
    final library = context.library;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await library.previewTimedMix(count, mood);
      if (!mounted) return;
      final base = '${timedMixMoods[result.mood]} · ${result.minutes} min';
      final names = library.user.lists
          .map((list) => list.name.toLowerCase())
          .toSet();
      var suggested = base;
      for (int i = 2; names.contains(suggested.toLowerCase()); i++) {
        suggested = '$base ($i)';
      }
      name.text = suggested;
      setState(() => plan = result);
    } catch (e) {
      if (mounted) setState(() => error = describeFailure(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    final selected = plan;
    if (busy || selected == null) return;
    final library = context.library;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final list = await library.saveTimedMix(selected, name.text);
      library.show('Playlist saved');
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          allowSnapshotting: false,
          builder: (_) =>
              _Collection(list.name, selected.songs, playlistId: list.id),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => error = describeFailure(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = plan, online = !context.library.offline;
    return _Screen(
      'Timed mix',
      ListView(
        padding: const EdgeInsets.all(gutter),
        children: [
          if (selected == null) ...[
            Text('How much time do you have?', style: context.display(29)),
            const SizedBox(height: 8),
            Text(
              'Pick a length and preview whole songs from your local library. Nothing is played or saved until you choose.',
              style: context.note,
            ),
            const SizedBox(height: 18),
            TextField(
              key: const ValueKey('timed-mix-minutes'),
              controller: minutes,
              enabled: !busy,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Minutes (1–120)'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: mood,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Mood'),
              items: [
                for (final entry in timedMixMoods.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: busy
                  ? null
                  : (value) {
                      if (value != null) setState(() => mood = value);
                    },
            ),
          ] else ...[
            Text('Your track preview', style: context.display(29)),
            const SizedBox(height: 8),
            Text(
              '${selected.songs.length} songs · ${clock(selected.duration)} of ${selected.minutes} min before fades',
              key: const ValueKey('timed-mix-summary'),
              style: context.note,
            ),
            const SizedBox(height: 10),
            for (final (index, song) in selected.songs.indexed)
              ListTile(
                key: ValueKey('timed-mix-track-$index'),
                contentPadding: EdgeInsets.zero,
                leading: Cover(song, size: 44),
                title: Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  song.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Text(clock(song.duration)),
              ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('timed-mix-name'),
              controller: name,
              enabled: !busy,
              maxLength: 60,
              decoration: const InputDecoration(labelText: 'Playlist name'),
            ),
          ],
          if (!online) const Text('Reconnect to your server first.'),
          if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                error!,
                key: const ValueKey('timed-mix-error'),
                style: TextStyle(color: context.colors.error),
              ),
            ),
          const SizedBox(height: 14),
          if (busy) const LinearProgressIndicator(),
          if (selected == null)
            FilledButton(
              onPressed: busy || !online ? null : preview,
              child: const Text('Preview'),
            )
          else ...[
            FilledButton(
              onPressed: busy || !online ? null : save,
              child: const Text('Save playlist'),
            ),
            TextButton(
              onPressed: busy
                  ? null
                  : () => setState(() {
                      plan = null;
                      error = null;
                    }),
              child: const Text('Adjust mix'),
            ),
          ],
        ],
      ),
    );
  }
}
