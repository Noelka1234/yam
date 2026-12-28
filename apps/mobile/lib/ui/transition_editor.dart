part of 'shell.dart';

bool _canEditTransition(YamPlayer player) => player.supportsSmartTransitions &&
    player.current != null && player.nextTrack != null &&
    player.current!.id != player.nextTrack!.id &&
    transitionLimit(player.current!, player.nextTrack!).inMilliseconds >= 250;

void _openTransitionEditor(BuildContext context) {
  final library = context.library, player = library.player;
  if (!_canEditTransition(player)) return;
  context.open(_TransitionEditor(library, player.current!, player.nextTrack!, library.user.key));
}

class _TransitionEditor extends StatefulWidget {
  const _TransitionEditor(this.library, this.outgoing, this.incoming, this.profileKey);
  final Library library;
  final Song outgoing, incoming;
  final String profileKey;

  @override
  State<_TransitionEditor> createState() => _TransitionEditorState();
}

class _TransitionEditorState extends State<_TransitionEditor> {
  late TransitionPreset preset;
  TransitionUnit unit = TransitionUnit.seconds;
  late final TextEditingController input;
  WaveformEnvelope? first, second;
  bool loading = true, saving = false;
  String? error;

  YamPlayer get player => widget.library.player;
  double get limit => transitionLimit(widget.outgoing, widget.incoming).inMilliseconds / 1000;
  double? get bpm => widget.outgoing.tempo;
  bool get knownTempo => bpm != null && bpm!.isFinite && bpm! > 0;
  bool get activePair => player.isTransitionPair(widget.outgoing.id, widget.incoming.id, widget.profileKey);
  double? get requested => preset == TransitionPreset.auto
      ? smartOverlap(widget.outgoing, widget.incoming, preferences: player.smartPreferences).inMilliseconds / 1000
      : transitionSeconds(double.tryParse(input.text) ?? double.nan, unit, bpm);
  bool get validLength => requested != null && requested! >= .25;
  double get overlap => validLength ? requested!.clamp(.25, limit).toDouble() : .25;

  @override
  void initState() {
    super.initState();
    final saved = player.pairTransition(widget.outgoing.id, widget.incoming.id);
    preset = saved?.preset ?? (player.smartTransitions ? TransitionPreset.auto : TransitionPreset.fade);
    input = TextEditingController(text: saved == null ? '4' : _number(saved.overlap.inMilliseconds / 1000));
    unawaited(_load());
  }

  Future<void> _load() async {
    // The local server intentionally has only one waveform worker; do not
    // request both windows concurrently or decode audio in the playback loop.
    final a = await widget.library.waveform(widget.outgoing, 'outro', widget.profileKey);
    if (!mounted) return;
    setState(() => first = a);
    final b = await widget.library.waveform(widget.incoming, 'intro', widget.profileKey);
    if (!mounted) return;
    setState(() { second = b; loading = false; });
  }

  String _number(double value) => value.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');

  void _selectPreset(TransitionPreset next) {
    setState(() {
      preset = next;
      if (next == TransitionPreset.fade) {
        unit = TransitionUnit.seconds;
        input.text = '4';
      }
      error = null;
    });
  }

  void _changeUnit(TransitionUnit next) {
    final current = overlap;
    final factor = transitionSeconds(1, next, bpm);
    if (factor == null) return;
    setState(() { unit = next; input.text = _number(current / factor); });
  }

  void _adjust(double value) {
    final factor = transitionSeconds(1, unit, bpm);
    if (factor == null) return;
    setState(() => input.text = _number(value / factor));
  }

  Future<void> _apply({bool reset = false}) async {
    if (saving || !activePair || (!reset && !validLength)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() { saving = true; error = null; });
    try {
      final ready = await widget.library.savePairTransition(
        widget.outgoing.id, widget.incoming.id, widget.profileKey,
        reset ? null : PairTransition(preset, seconds(overlap)),
      );
      if (!mounted) return;
      widget.library.show(!ready
        ? 'Saved for the next time this pair plays. The current join has already begun.'
        : reset ? 'Playback default restored.' : 'Transition saved for this song pair.');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() { saving = false; error = describeFailure(e); });
    }
  }

  Widget _track(BuildContext context, Song song, String label) => Row(
    children: [
      Cover(song, size: 44),
      const SizedBox(width: 10),
      Expanded(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: context.label),
          Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600)),
          Text([song.artist, song.bpm == null ? 'Tempo unknown' : '${song.bpm} BPM',
            song.key ?? 'Key unknown'].join(' · '),
            maxLines: 2, overflow: TextOverflow.ellipsis, style: context.note),
        ],
      )),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: player,
    builder: (context, _) {
      final smart = preset == TransitionPreset.auto;
      final colors = context.colors;
      return _Screen(
        'Edit transition',
        Column(children: [
          Expanded(child: ListView(
          padding: const EdgeInsets.all(gutter),
          children: [
            _track(context, widget.outgoing, 'OUTGOING · END'),
            const SizedBox(height: 12),
            _track(context, widget.incoming, 'INCOMING · START'),
            const SizedBox(height: 14),
            Semantics(
              label: 'Local song peak envelopes. Shaded area is the estimated overlap.',
              image: true,
              child: Container(
                height: 146,
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh.withValues(alpha: .78),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: colors.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: CustomPaint(painter: _EnvelopePainter(
                  first, second, overlap,
                  math.min(12.0, widget.outgoing.duration.inMilliseconds / 1000),
                  math.min(12.0, widget.incoming.duration.inMilliseconds / 1000),
                  colors.onSurface, colors.primary, colors.tertiary,
                )),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              loading ? 'Loading local audio envelopes…'
                : first != null && second != null ? 'Local peaks · shaded region is the planned overlap'
                : 'Some waveforms are unavailable. Reconnect or update your Yam server; overlap controls still work.',
              key: const ValueKey('waveform-status'),
              style: context.note,
            ),
            const SizedBox(height: 16),
            Text('Transition', style: context.display(19)),
            Wrap(
              spacing: 8, runSpacing: 4,
              children: [
                for (final item in TransitionPreset.values)
                  ChoiceChip(label: Text(switch(item) {
                    TransitionPreset.auto => 'Auto', TransitionPreset.fade => 'Fade',
                    TransitionPreset.custom => 'Custom',
                  }), selected: preset == item, onSelected: saving ? null : (_) => _selectPreset(item)),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: TextField(
                  key: const ValueKey('transition-amount'),
                  controller: input,
                  enabled: !smart && !saving,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Overlap length'),
                  onChanged: (_) => setState(() {}),
                )),
                const SizedBox(width: 12),
                Expanded(child: InputDecorator(
                  decoration: const InputDecoration(labelText: 'Unit', isDense: true),
                  child: DropdownButtonHideUnderline(child: DropdownButton<TransitionUnit>(
                    key: const ValueKey('transition-unit'),
                    value: unit, isExpanded: true, isDense: true,
                    onChanged: preset == TransitionPreset.custom && !saving
                        ? (value) { if (value != null) _changeUnit(value); } : null,
                    items: [
                      for (final item in TransitionUnit.values)
                        DropdownMenuItem(value: item, enabled: item == TransitionUnit.seconds || knownTempo,
                          child: Text(switch(item) {
                            TransitionUnit.seconds => 'Seconds',
                            TransitionUnit.beats => 'Beats',
                            TransitionUnit.bars => 'Bars (4 beats)',
                          }, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    ],
                  )),
                )),
              ],
            ),
            Slider(
              key: const ValueKey('transition-slider'),
              value: overlap, min: .25, max: limit,
              label: '${overlap.toStringAsFixed(2)} seconds',
              semanticFormatterCallback: (v) => '${v.toStringAsFixed(2)} seconds',
              onChanged: smart || saving || limit <= .25 ? null : _adjust,
            ),
            Text(validLength
              ? '${smart ? 'Estimated auto overlap' : 'Planned overlap'}: ${overlap.toStringAsFixed(2)} s${requested! > limit ? ' (shortened to fit)' : ''}'
              : 'Choose at least 0.25 seconds.',
              key: const ValueKey('transition-plan'), style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text('Original speed · local audio · saved for this pair', style: context.note),
            const SizedBox(height: 4),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('About timing and preview'),
              children: [
                Text('Bars are estimated from four beats at the outgoing tempo, not a detected beat grid. Pair Auto adapts to cached BPM, key and energy using your saved global Smart controls, even in Direct mode. Actual fades may be shorter when preloading finishes late, tracks are short, or playback needs converted audio or server EQ.',
                  style: context.note),
                const SizedBox(height: 8),
                Text('Native audio audition is not available yet. Apply the transition and let the current song finish naturally to hear it. Play mode for other pairs stays unchanged.',
                  style: context.note),
              ],
            ),
          ],
        )),
          Padding(
            padding: const EdgeInsets.fromLTRB(gutter, 6, gutter, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!activePair)
                  Text('The next song changed. Reopen the editor for the current queue.',
                    style: TextStyle(color: colors.error)),
                if (error != null) Text(error!, style: TextStyle(color: colors.error)),
                Row(children: [
                  Expanded(flex: 2, child: TextButton(
                    onPressed: activePair && !saving ? () => _apply(reset: true) : null,
                    child: const Text('Use playback default', textAlign: TextAlign.center),
                  )),
                  const SizedBox(width: 8),
                  Expanded(flex: 3, child: FilledButton(
                    onPressed: activePair && validLength && !saving ? () => _apply() : null,
                    child: const Text('Apply to next transition', textAlign: TextAlign.center),
                  )),
                ]),
              ],
            ),
          ),
        ]),
        player: false,
      );
    },
  );

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }
}

class _EnvelopePainter extends CustomPainter {
  const _EnvelopePainter(this.first, this.second, this.overlap, this.a, this.b,
    this.ink, this.outColor, this.inColor);
  final WaveformEnvelope? first, second;
  final double overlap, a, b;
  final Color ink, outColor, inColor;

  @override
  void paint(Canvas canvas, Size size) {
    final left = first?.duration ?? a, right = second?.duration ?? b;
    final mix = overlap.clamp(0, math.min(left, right)).toDouble();
    final total = math.max(.001, left + right - mix);
    final end = size.width * left / total, start = size.width * (left - mix) / total;
    canvas.drawRect(Rect.fromLTRB(start, 0, end, size.height),
      Paint()..color = ink.withValues(alpha: .14));
    final axis = Paint()..color = ink.withValues(alpha: .22);
    for (final y in [size.height*.25, size.height*.75]) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), axis);
    }
    void draw(WaveformEnvelope? wave, double x1, double x2, double y, Color color) {
      if (wave == null) return;
      final step = (x2-x1)/wave.peaks.length;
      final paint = Paint()..color = color;
      for (int i = 0; i < wave.peaks.length; i++) {
        final h = math.max(1.0, wave.peaks[i]*size.height*.41);
        final x = x1 + i*step;
        canvas.drawRect(Rect.fromLTWH(x, y-h/2, math.max(.5, step*.72), h), paint);
      }
    }
    draw(first, 0, end, size.height*.25, outColor);
    draw(second, start, size.width, size.height*.75, inColor);
  }

  @override
  bool shouldRepaint(covariant _EnvelopePainter old) =>
      old.first != first || old.second != second || old.overlap != overlap ||
      old.a != a || old.b != b || old.ink != ink || old.outColor != outColor || old.inColor != inColor;
}
