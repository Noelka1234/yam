part of 'shell.dart';

bool _canEditTransition(YamPlayer player) => player.supportsSmartTransitions &&
    player.current != null && player.nextTrack != null &&
    player.current!.id != player.nextTrack!.id &&
    transitionLimit(player.current!, player.nextTrack!).inMilliseconds >= 250;

void _openTransitionEditor(BuildContext context, {List<Song>? list, String? scope}) {
  final library = context.library, player = library.player;
  if (list == null && !_canEditTransition(player) || list != null && list.isEmpty) return;
  context.open(_TransitionEditor(library, list?.first ?? player.current!,
      list == null ? player.nextTrack! : list.elementAtOrNull(1) ?? list.first, library.user.key,
      scope ?? player.listKey, list == null ? player.order.generation : null));
}

class _TransitionEditor extends StatefulWidget {
  const _TransitionEditor(this.library, this.outgoing, this.incoming, this.profileKey, this.scope, this.generation);
  final Library library;
  final Song outgoing, incoming;
  final String profileKey;
  final String? scope;
  final int? generation;
  String get target => scope == null ? 'queue' : scope!.startsWith('mix:') ? 'mix' : 'playlist';

  @override
  State<_TransitionEditor> createState() => _TransitionEditorState();
}

class _TransitionEditorState extends State<_TransitionEditor> {
  late TransitionPreset preset;
  late SmartPreferences preferences;
  TransitionUnit unit = TransitionUnit.seconds;
  late final TextEditingController input;
  WaveformEnvelope? first, second;
  bool loading = true, saving = false;
  String? error;

  YamPlayer get player => widget.library.player;
  double get limit => transitionLimit(widget.outgoing, widget.incoming).inMilliseconds / 1000;
  double? get bpm => widget.outgoing.tempo;
  bool get knownTempo => bpm != null && bpm!.isFinite && bpm! > 0;
  bool get activePair => widget.library.profile?.key == widget.profileKey &&
      (widget.generation == null || widget.generation == player.order.generation &&
       widget.scope == player.listKey && player.current == widget.outgoing && player.nextTrack == widget.incoming);
  bool get preview => widget.outgoing.id != widget.incoming.id && limit >= .25;
  double? get requested => preset == TransitionPreset.auto
      ? refineSmartOverlap(smartOverlap(widget.outgoing, widget.incoming, preferences: preferences),
          widget.outgoing, widget.incoming, first?.timing, second?.timing, preferences).inMilliseconds / 1000
      : transitionSeconds(double.tryParse(input.text) ?? double.nan, unit, bpm);
  bool get validLength => preset == TransitionPreset.off || preset == TransitionPreset.auto ||
      requested != null && requested! >= .25 && requested! <= 10;
  double get overlap => preset == TransitionPreset.off || !validLength ? 0 :
      requested!.clamp(0, preview ? limit : 10).toDouble();

  @override
  void initState() {
    super.initState();
    final saved = player.policyFor(widget.scope);
    preset = saved.preset;
    preferences = saved.preferences;
    input = TextEditingController(text: _number(saved.overlap.inMilliseconds / 1000));
    if (!preview) { loading = false; return; }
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

  Future<void> _apply() async {
    if (saving || !activePair || !validLength) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() { saving = true; error = null; });
    try {
      final length = preset == TransitionPreset.fade || preset == TransitionPreset.custom
          ? seconds(requested!) : player.policyFor(widget.scope).overlap;
      final ready = await widget.library.saveTransitions(widget.profileKey, widget.scope,
        TransitionPolicy(preset, length, preferences));
      if (!mounted) return;
      widget.library.show(ready ? 'Transitions saved for this ${widget.target}.'
          : 'Saved. The current fade has already started.');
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
            Text('Applies to every join in this ${widget.target}.', style: context.note),
            const SizedBox(height: 10),
            if (preview) ...[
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
            ],
            Text('Transition', style: context.display(19)),
            Wrap(
              spacing: 8, runSpacing: 4,
              children: [
                for (final item in TransitionPreset.values)
                  ChoiceChip(label: Text(item.label), selected: preset == item, onSelected: saving ? null : (_) => _selectPreset(item)),
              ],
            ),
            const SizedBox(height: 12),
            if (smart) ...[
              Wrap(spacing: 6, children: [
                for (final strength in SmartStrength.values)
                  ChoiceChip(label: Text(strength.name[0].toUpperCase() + strength.name.substring(1)),
                    selected: strength == preferences.strength,
                    onSelected: (_) => setState(() => preferences = SmartPreferences(
                        strength: strength, maxSeconds: preferences.maxSeconds))),
              ]),
              Text('Maximum overlap · ${preferences.maxSeconds} s'),
              Slider(min: 1, max: 10, divisions: 9, value: preferences.maxSeconds.toDouble(),
                onChanged: (v) => setState(() => preferences = SmartPreferences(
                    strength: preferences.strength, maxSeconds: v.round()))),
            ] else if (preset != TransitionPreset.off) ...[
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
              value: (requested ?? .25).clamp(.25, 10).toDouble(), min: .25, max: 10,
              label: '${overlap.toStringAsFixed(2)} seconds',
              semanticFormatterCallback: (v) => '${v.toStringAsFixed(2)} seconds',
              onChanged: saving ? null : _adjust,
            ),
            ],
            Text(preset == TransitionPreset.off ? 'No overlap' : validLength
              ? '${smart ? 'Estimated auto overlap' : 'Planned overlap'}: ${overlap.toStringAsFixed(2)} s${requested! > limit ? ' (shortened to fit)' : ''}'
              : 'Choose 0.25 to 10 seconds.',
              key: const ValueKey('transition-plan'), style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text('Auto can refine timing from local beats and quiet edges. Fade and Custom use one duration throughout. '
                'Short tracks or late preparation can shorten a fade. Beats and four-beat bars use the preview tempo.', style: context.note),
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
                  Expanded(flex: 3, child: FilledButton(
                    onPressed: activePair && validLength && !saving ? () => _apply() : null,
                    child: Text('Apply to entire ${widget.target}', textAlign: TextAlign.center),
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
