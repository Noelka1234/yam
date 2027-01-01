part of 'output.dart';

/// Session-level focus belongs to the audio-service handler, not either
/// individual decoder. A second player must never steal the first one's focus.
abstract interface class PlaybackSession {
  Future<bool> activate();
  Future<void> deactivate();
  Stream<AudioInterruptionEvent> get interruptions;
  Stream<void> get noisy;
}

class _ManagedPlaybackSession implements PlaybackSession {
  final _session = AudioSession.instance;
  @override
  Future<bool> activate() async => (await _session).setActive(true);
  @override
  Future<void> deactivate() async { await (await _session).setActive(false); }
  @override
  Stream<AudioInterruptionEvent> get interruptions async* {
    yield* (await _session).interruptionEventStream;
  }
  @override
  Stream<void> get noisy async* {
    yield* (await _session).becomingNoisyEventStream;
  }
}

class _SmartPlan {
  const _SmartPlan(this.source, this.overlap, this.trimQuietOutro, [this.section]);
  final AudioSource source;
  final Duration overlap;
  final bool trimQuietOutro;
  final DjSection? section;
}

/// Two-deck smart crossfade controller. The active deck remains authoritative
/// for position, pause state, history, and media notification until its native
/// completion. A standby failure therefore cannot advance the app's queue.
class DeckMixer implements SmartOutput {
  DeckMixer(
    FadeDeck Function() create, {
    required this.enableSmart,
    this.enableDjSections = false,
    PlaybackSession? session,
    this.clockWatchInterval = const Duration(seconds: 1),
    this.readyStallTimeout = const Duration(seconds: 12),
  }) : _create = create,
       _active = create(),
       _session = session {
    _watch(_active);
    if (session != null) {
      _subscriptions.add(session.interruptions.listen(_interrupt));
      _subscriptions.add(session.noisy.listen((_) => unawaited(_quiet(pause()))));
    }
  }

  final FadeDeck Function() _create;
  final bool enableSmart, enableDjSections;
  // Android decoder clock recovery also runs when gapless/Smart are off.
  final Duration clockWatchInterval, readyStallTimeout;
  final PlaybackSession? _session;
  FadeDeck _active;
  FadeDeck? _spare;
  final _changes = StreamController<void>.broadcast();
  final _errors = StreamController<void>.broadcast();
  final _positions = StreamController<Duration>.broadcast();
  final _subscriptions = <StreamSubscription<dynamic>>[];

  _SmartPlan? _plan;
  // Visual-only edge notifications: no animation clock on the audio path.
  final mixedIncoming = ValueNotifier<AudioSource?>(null);
  int _generation = 0, _playRequest = 0;
  bool _closed = false, _wanted = false, _preloading = false,
      _prepared = false, _starting = false, _resumeAfterInterruption = false,
      _seeking = false;
  Duration? _fadeStart, _lastPosition;
  AudioSource? _positionSource;
  bool _pcmReady = false, _pcmSwitching = false, _pcmActive = false, _pcmRecovering = false;
  AudioSource? _pcmOutgoing;
  Duration? _pcmStart, _pcmLength;
  Duration? get pcmOverlap => _pcmLength;
  bool _sectionReady = false, _lastSectionHandoff = false;
  bool get supportsDjSections => enableDjSections &&
      _active is DjSectionSpliceDeck && (_active as DjSectionSpliceDeck).supportsPcmSplice;
  bool takeDjSectionHandoff() {
    final value = _lastSectionHandoff;
    _lastSectionHandoff = false;
    return value;
  }

  Duration _fadeLength = Duration.zero;
  double _duck = 1;
  Timer? _fadeTimer, _clockTimer;
  final _clock = Stopwatch()..start();
  Duration? _progressPosition;
  int _lastProgressMs = 0, _seekGraceUntil = 0;
  bool _clockFailed = false;
  String? _recoveryReason;
  String? takeRecoveryReason() {
    final reason = _recoveryReason;
    _recoveryReason = null;
    return reason;
  }
  Future<void> waitForRetiredDeck() => _cleanup;
  Future<void> _cleanup = Future.value(), _pauseWork = Future.value();
  Future<void>? _gainWrite;
  final _gainClock = Stopwatch()..start();
  int _lastGainMs = -50;

  @override
  bool get supportsGapless => _active.supportsGapless;
  @override
  bool get supportsSmartTransitions => enableSmart;
  // Once standby playback is requested the native boundary owns this join.
  // Editor-only changes must not cut or restart an already committed fade.
  bool get transitionInProgress => _starting;
  @override
  AudioSource? get activeSource => _active.activeSource;
  @override
  bool get playing => _pcmSwitching ? _wanted : _active.playing;
  @override
  Duration get position => _active.position;
  @override
  ProcessingState get state => _active.state;
  @override
  Stream<void> get changes => _changes.stream;
  @override
  Stream<void> get errors => _errors.stream;
  @override
  Stream<Duration> get positions => _positions.stream;

  void _watch(FadeDeck deck) {
    _subscriptions.add(deck.changes.listen((_) {
      if (_closed) return;
      if (deck == _active) {
        // Once recovery is requested, suppress late events from the old
        // decoder until the handler has loaded a new source.
        if (_clockFailed || _acceptPcmHandoff() || _complete()) return;
        _changes.add(null);
      }
      _tick();
    }));
    _subscriptions.add(deck.positions.listen((position) {
      if (_closed) return;
      if (deck == _active) {
        if (_observePosition()) return;
        _positions.add(position);
      }
      _tick();
    }));
    _subscriptions.add(deck.errors.listen((_) {
      if (_closed) return;
      if (deck == _active) {
        if (_pcmActive && _recoverPcm()) return;
        // A trailing completed event from an errored decoder isn't EOF.
        if (_clockFailed) return;
        _clockFailed = true;
        _clockTimer?.cancel();
        unawaited(_cancelPlan());
        _errors.add(null);
      } else if (deck == _spare && _plan != null) {
        // A failed standby is not a failure of the track the listener hears.
        unawaited(_cancelPlan());
      }
    }));
  }

  // Media3's Dart position stream extrapolates between native anchors.
  // A decoder flush may reset that anchor many seconds backwards without a
  // completed state or error. This guard must cover *standalone* streams,
  // not just Smart joins. It diagnoses recovery, never invents completion.
  void _resetClock(AudioSource? source, Duration position, {bool seekGrace = false}) {
    _positionSource = source;
    _lastPosition = _progressPosition = position;
    _lastProgressMs = _clock.elapsedMilliseconds;
    _seekGraceUntil = seekGrace ? _lastProgressMs + 1200 : 0;
  }

  bool _clockFailure(String reason) {
    if (_clockFailed) return true;
    _clockFailed = true;
    _recoveryReason = reason;
    debugPrint('YamPlayback clock recovery: positionMs=${_active.position.inMilliseconds} '
      'highWaterMs=${_lastPosition?.inMilliseconds} '
      'decoderDurationMs=${_active.duration?.inMilliseconds} state=${_active.state.name}');
    _clockTimer?.cancel();
    unawaited(_cancelPlan());
    _errors.add(null);
    return true;
  }

  bool _observePosition() {
    final source = _active.activeSource, position = _active.position;
    if (_clockFailed) return true;
    if (source != _positionSource) {
      _resetClock(source, position);
      _clockFailed = false;
      return false;
    }
    if (!enableSmart || source == null) return false;
    final now = _clock.elapsedMilliseconds, duration = _active.duration;
    if (_seeking || !_wanted || !_active.playing || now < _seekGraceUntil) {
      _lastPosition = _progressPosition = position;
      _lastProgressMs = now;
      return false;
    }
    if (_active.state != ProcessingState.ready) {
      // A buffering/loading interruption is not completion or a stalled
      // *ready* audio clock. Retain the high-water position to detect a real
      // unrequested rewind when the decoder returns to ready.
      _lastProgressMs = now;
      return false;
    }
    final previous = _lastPosition;
    if (previous != null) {
      final rewind = previous - position;
      final nearEnd = duration != null && duration > Duration.zero &&
          duration - previous <= const Duration(seconds: 3);
      if (rewind >= const Duration(seconds: 5) ||
          nearEnd && rewind > const Duration(seconds: 2)) {
        return _clockFailure('Playback unexpectedly rewound. Retrying the stream.');
      }
    }
    // A small audio timestamp correction is normal. Use a high-water mark
    // so a series of smaller regressions cannot hide a substantial rewind.
    if (previous == null || position > previous) _lastPosition = position;
    final progress = _progressPosition;
    if (progress == null || position - progress >= const Duration(milliseconds: 150)) {
      _progressPosition = position;
      _lastProgressMs = now;
    }
    // positionStream is distinct: at a clamped end it can stop emitting.
    // The independent timer detects a native ready/playing decoder stuck
    // near its own known duration, without using estimated library duration.
    if (duration != null && duration > Duration.zero &&
        duration - position <= const Duration(seconds: 2) &&
        now - _lastProgressMs >= readyStallTimeout.inMilliseconds) {
      return _clockFailure('Playback stalled near the end. Retrying the stream.');
    }
    return false;
  }

  void _watchClock() {
    _clockTimer?.cancel();
    if ((enableSmart || enableDjSections) && !_closed && _wanted && !_clockFailed) {
      _clockTimer = Timer.periodic(clockWatchInterval, (_) => _observePosition());
    }
  }

  static Future<void> _quiet(Future<void> task) async {
    try { await task; } catch (_) {}
  }

  FadeDeck _standby() {
    if (_spare == null) {
      final deck = _spare = _create();
      _watch(deck);
    }
    return _spare!;
  }

  bool _valid(int generation, _SmartPlan plan) =>
      !_closed && generation == _generation && _plan == plan;

  Future<void> _enqueueCleanup(Future<void> Function() task) {
    final work = _cleanup.then((_) => task());
    _cleanup = _quiet(work);
    return work;
  }

  // Invalidate synchronously before stopping the spare. New loads wait for
  // cleanup, but a long in-flight native preload is interruptible by stop().
  Future<void> _cancelPlan({bool retain = false}) {
    if (!enableSmart) {
      _generation++;
      return Future.value();
    }
    final oldPlan = _plan, spare = _spare, active = _active;
    final generation = ++_generation;
    _plan = retain ? oldPlan : null;
    if (spare is PcmSpliceDeck) spare.cancelPcmPreparation();
    mixedIncoming.value = null;
    _pcmReady = _pcmSwitching = _pcmActive = false;
    _sectionReady = false;
    if (_pcmRecovering) _seeking = false;
    _pcmRecovering = false;
    _pcmOutgoing = null;
    _pcmStart = _pcmLength = null;
    _preloading = _prepared = _starting = false;
    _fadeStart = null;
    _fadeLength = Duration.zero;
    _fadeTimer?.cancel();
    _fadeTimer = null;
    final paused = spare == null ? Future<void>.value() : _quiet(spare.pause());
    return _enqueueCleanup(() async {
      await paused;
      await _gainWrite;
      // The spare is silent before we restore the current recording. Do not
      // postpone its full gain until the unused decoder has been released.
      if (!_closed && generation == _generation && active == _active) {
        await _quiet(active.gain(_duck));
      }
      if (spare != null && spare != _active) {
        await _quiet(spare.stop());
        await _quiet(spare.gain(0));
      }
    });
  }

  @override
  Future<bool> prepareNext(AudioSource current, AudioSource? next) async {
    final active = _active;
    final interruptedSwitch = _pcmSwitching;
    final cleanup = _cancelPlan();
    final generation = _generation;
    await cleanup;
    final valid = !_closed && generation == _generation && active == _active &&
        active.activeSource == current && await active.prepareNext(current, next);
    if (valid && interruptedSwitch && _wanted && !active.playing &&
        generation == _generation && active == _active) {
      unawaited(_quiet(active.play()));
    }
    return valid;
  }

  @override
  Future<bool> prepareSmart(AudioSource current, AudioSource? next, Duration overlap,
      {bool trimQuietOutro = false, DjSection? section}) async {
    if (!enableSmart && !(supportsDjSections && section != null)) return prepareNext(current, null);
    if (overlap <= Duration.zero || next == null) {
      // Repeat-one and other zero-overlap Smart joins use the independent
      // direct path, not a second item on an eager native source sequence.
      return prepareNext(current, null);
    }
    final active = _active;
    final interruptedSwitch = _pcmSwitching;
    final cleanup = _cancelPlan();
    final generation = _generation;
    await cleanup;
    bool valid() => !_closed && generation == _generation && active == _active &&
        active.activeSource == current;
    if (!valid()) return false;
    // Do not let the single-player native gapless queue also advance to the
    // same track that the spare deck is going to play.
    if (!await active.prepareNext(current, null) || !valid()) return false;
    if (interruptedSwitch && _wanted && !active.playing) unawaited(_quiet(active.play()));
    final duration = active.duration;
    final measured = supportsDjSections && section != null && duration != null &&
        section.validFor(duration) && section.start > active.position + const Duration(seconds: 3)
        ? section : null;
    if (!enableSmart && measured == null) return false;
    _plan = _SmartPlan(next, Duration(milliseconds: overlap.inMilliseconds.clamp(1, 10000)), trimQuietOutro, measured);
    _tick();
    return true;
  }

  Duration? _remaining() {
    final duration = _active.duration;
    return duration == null ? null : duration - _active.position;
  }

  Future<void> _preload(_SmartPlan plan, int generation) async {
    _preloading = true;
    try {
      await _cleanup;
      if (!_valid(generation, plan)) return;
      final spare = _standby();
      await spare.gain(0);
      if (!_valid(generation, plan)) return;
      await spare.open(plan.source, Duration.zero);
      if (!_valid(generation, plan)) return;
      var ready = spare.activeSource == plan.source && spare.state == ProcessingState.ready;
      if (!ready || spare.duration == null) {
        await _cancelPlan();
        return;
      }
      final section = plan.section;
      if (section != null && spare is DjSectionSpliceDeck && supportsDjSections &&
          spare.supportsPcmSplice && _active.duration != null &&
          section.validFor(_active.duration!) &&
          section.start > _active.position + const Duration(seconds: 3)) {
        final outgoing = _active.activeSource!;
        final rendered = await spare.prepareDjSectionSplice(
            outgoing,_active.duration!,plan.source,section);
        if (!_valid(generation,plan)) return;
        if (rendered && spare.isPcmMix) {
          final start = spare.pcmMixStart;
          if (start != null && (start-section.start).abs() <= const Duration(milliseconds: 20) &&
              start > _active.position) {
            _pcmStart = start;
            _pcmLength = section.overlap;
            _pcmOutgoing = outgoing;
            _sectionReady = _pcmReady = _prepared = true;
            return;
          }
        }
        // The early renderer was unavailable or late. On a section-only
        // platform (iOS experiment) never fall into regular dual-deck fades.
        if (!enableSmart) {
          await _cancelPlan();
          return;
        }
        // Android can keep its existing non-section Smart fallback.
        await spare.open(plan.source,Duration.zero);
        if (!_valid(generation,plan)) return;
        ready = spare.activeSource == plan.source && spare.state == ProcessingState.ready;
        if (!ready) {
          await _cancelPlan();
          return;
        }
      }
      if (!enableSmart) {
        await _cancelPlan();
        return;
      }
      if (_canPcm(plan) && spare is PcmSpliceDeck && spare.supportsPcmSplice &&
          (plan.section == null || (_remaining() ?? Duration.zero) <= plan.overlap + const Duration(seconds: 25))) {
        final outgoing = _active.activeSource!, duration = _active.duration!;
        final length = _plannedLength(spare, plan);
        if (length >= const Duration(milliseconds: 250) &&
            duration - _active.position > length + const Duration(seconds: 2)) {
          final rendered = await spare.preparePcmSplice(outgoing, duration, plan.source, length,
              trimQuietOutro: plan.trimQuietOutro);
          if (!_valid(generation, plan)) return;
          if (rendered && spare.isPcmMix) {
            final start = spare.pcmMixStart;
            if (start == null || start <= _active.position || start > duration - length) {
              await _cancelPlan();
              return;
            }
            _pcmStart = start;
            _pcmLength = length;
            _pcmOutgoing = outgoing;
            _pcmReady = _prepared = true;
            debugPrint('YamPlayback single PCM splice staged overlapMs=${length.inMilliseconds}');
            return;
          }
          // Unsupported or interrupted decoding leaves the original track
          // untouched. Reopen the ordinary standby only while time remains.
          if ((_remaining() ?? Duration.zero) <= const Duration(milliseconds: 500)) {
            await _cancelPlan();
            return;
          }
          await spare.open(plan.source, Duration.zero);
          if (!_valid(generation, plan)) return;
          ready = spare.activeSource == plan.source && spare.state == ProcessingState.ready;
        }
      }
      _prepared = ready;
    } catch (_) {
      if (_valid(generation, plan)) await _cancelPlan();
    } finally {
      if (_valid(generation, plan)) {
        _preloading = false;
        _tick();
      }
    }
  }

  bool _canPcm(_SmartPlan plan) {
    final deck = _active;
    return deck is PcmSpliceDeck && deck.supportsPcmSplice &&
        _pcmSource(deck.activeSource) && _pcmSource(plan.source) && deck.duration != null;
  }

  // One audible decoder: only switch to the already loaded WAV when the
  // outgoing deck has acknowledged its pause. Public position/source remain
  // the outgoing song until the native sequence reaches its clipped successor.
  // The exact output seam is deliberately gated on real-device verification.
  void _startPcm(PcmSpliceDeck spare, _SmartPlan plan) {
    final generation = _generation, old = _active, start = _pcmStart!;
    _starting = _pcmSwitching = true;
    unawaited(_quiet(_enqueueCleanup(() async {
      if (!_valid(generation, plan) || old != _active) return;
      // A pause can arrive between queuing this seam and executing it. The
      // original is still selected; discard the staged clip and replan on
      // resume rather than leaving the switching state permanently armed.
      if (!_wanted) {
        scheduleMicrotask(() { if (_valid(generation, plan)) unawaited(_cancelPlan(retain: true)); });
        return;
      }
      try {
        await old.pause().timeout(const Duration(milliseconds: 900));
        if (!_valid(generation, plan) || !_wanted || old != _active) return;
        final delta = old.position - start;
        // A delayed seek or a missed boundary must never cut the old track
        // to an unrelated position. Explicitly fall back to normal playback.
        if (delta < const Duration(milliseconds: -80) ||
            delta > const Duration(milliseconds: 250) || old.playing) {
          throw StateError('PCM boundary missed');
        }
        if (delta > const Duration(milliseconds: 10)) {
          await spare.seekPcmOffset(delta).timeout(const Duration(milliseconds: 750));
        }
        if (!_valid(generation, plan) || !_wanted || old != _active) return;
        await spare.gain(_duck).timeout(const Duration(milliseconds: 750));
        if (!_valid(generation, plan) || !_wanted || old != _active) return;
        _active = spare;
        _spare = old;
        _pcmReady = _pcmSwitching = false;
        _pcmActive = true;
        _resetClock(spare.activeSource, spare.position, seekGrace: true);
        debugPrint('YamPlayback single PCM splice started lateMs=${delta.inMilliseconds}');
        unawaited(spare.play().catchError((Object _) {
          if (_valid(generation, plan)) _recoverPcm();
        }));
      } catch (_) {
        if (_valid(generation, plan)) {
          // Do not await _cancelPlan inside the queued cleanup work.
          scheduleMicrotask(() {
            if (!_valid(generation, plan)) return;
            final cleanup = _cancelPlan();
            final fallbackGeneration = _generation;
            unawaited(_quiet(cleanup.then((_) async {
              if (fallbackGeneration == _generation && _wanted && old == _active && !old.playing) {
                await old.play();
              }
            })));
          });
        }
      } finally {
        // A user pause during the seam keeps the original song selected.
        if (_valid(generation, plan) && !_wanted && _pcmSwitching) {
          scheduleMicrotask(() { if (_valid(generation, plan)) unawaited(_cancelPlan(retain: true)); });
        }
      }
    })));
  }

  bool _recoverPcm() {
    final old = _spare, failed = _active, plan = _plan;
    if (!_pcmActive || old == null || plan == null ||
        failed.activeSource != _pcmOutgoing || old.activeSource != _pcmOutgoing) {
      return false;
    }
    final at = failed.position;
    _active = old;
    _spare = failed;
    final cleanup = _cancelPlan();
    final generation = _generation;
    _seeking = _pcmRecovering = true;
    unawaited(_quiet(cleanup.then((_) async {
      if (_closed || generation != _generation || old != _active) return;
      try {
        await old.seek(at);
        if (generation != _generation) return;
        _resetClock(old.activeSource, at, seekGrace: true);
        if (_wanted) unawaited(_quiet(old.play()));
      } finally {
        if (generation == _generation) _seeking = _pcmRecovering = false;
      }
    })));
    return true;
  }

  bool _acceptPcmHandoff() {
    final plan = _plan;
    if (!_pcmActive || plan == null || _active.activeSource != plan.source) return false;
    final retired = _spare, current = _active;
    _lastSectionHandoff = _sectionReady;
    _sectionReady = false;
    _generation++;
    _plan = null;
    mixedIncoming.value = null;
    _pcmReady = _pcmSwitching = _pcmActive = false;
    _pcmOutgoing = null;
    _pcmStart = _pcmLength = null;
    _starting = _prepared = _preloading = false;
    _resetClock(current.activeSource, current.position);
    _clockFailed = false;
    // Queue cleanup before announcing native handoff: the handler may now
    // dispose a temporary outgoing conversion, but its old deck still owns it.
    if (retired != null) unawaited(_enqueueCleanup(() => _quiet(retired.stop())));
    debugPrint('YamPlayback single PCM splice completed incomingMs=${current.position.inMilliseconds}');
    _changes.add(null);
    _positions.add(current.position);
    return true;
  }

  Duration _plannedLength(FadeDeck spare, _SmartPlan plan) {
    final a = _active.duration, b = spare.duration;
    if (a == null || b == null) return Duration.zero;
    return Duration(milliseconds: math.min(plan.overlap.inMilliseconds,
        math.min(a.inMilliseconds ~/ 2, b.inMilliseconds ~/ 2)));
  }

  void _levels(double incoming) {
    final now = _gainClock.elapsedMilliseconds;
    if (_gainWrite != null || _spare == null || now - _lastGainMs < 50) return;
    _lastGainMs = now;
    final active = _active, spare = _spare!, generation = _generation;
    final (outGain, inGain) = blendGains(incoming);
    final work = Future.wait([
      active.gain(_duck * outGain),
      spare.gain(_duck * inGain),
    ]).then<void>((_) {}, onError: (Object _, StackTrace _) {
      if (_generation == generation) {
        // Do not await cleanup from within the gain future it waits for.
        scheduleMicrotask(() { if (_generation == generation) unawaited(_cancelPlan()); });
      }
    });
    _gainWrite = work;
    unawaited(work.whenComplete(() {
      if (_gainWrite == work) _gainWrite = null;
    }));
  }

  void _startSpare(FadeDeck spare, _SmartPlan plan) {
    _starting = true;
    final generation = _generation;
    _fadeTimer ??= Timer.periodic(const Duration(milliseconds: 50), (_) => _tick());
    unawaited(spare.play().catchError((Object _) {
      if (_valid(generation, plan)) unawaited(_cancelPlan());
    }));
  }

  // The actual native completion, not the estimate or fade timer, commits
  // the handoff. Until then the outgoing source owns all application controls.
  bool _complete() {
    if (_pcmActive) {
      if (_active.state == ProcessingState.completed) return _recoverPcm();
      return false;
    }
    if (_pcmSwitching || _active.state != ProcessingState.completed || _plan == null) {
      return false;
    }
    final spare = _spare;
    if (!_starting || spare == null || !spare.playing ||
        spare.state != ProcessingState.ready || spare.position <= Duration.zero) {
      unawaited(_cancelPlan());
      return false;
    }
    final old = _active;
    _active = spare;
    _spare = old;
    _resetClock(spare.activeSource, spare.position);
    _clockFailed = false;
    _generation++;
    _plan = null;
    _starting = _prepared = _preloading = false;
    _fadeStart = null;
    _fadeLength = Duration.zero;
    _fadeTimer?.cancel();
    _fadeTimer = null;
    // Notify only after the swap, so the handler records exactly one finish
    // and announces the new source at its real already-overlapped position.
    _changes.add(null);
    _positions.add(_active.position);
    unawaited(_enqueueCleanup(() async {
      await _gainWrite;
      // The old recording has actually ended, so the incoming deck can
      // reach full gain before releasing the old decoder.
      if (!_closed && spare == _active) await _quiet(spare.gain(_duck));
      if (old != _active) await _quiet(old.stop());
    }));
    return true;
  }

  void _tick() {
    if (_closed || _clockFailed || _plan == null || _seeking) return;
    if (_acceptPcmHandoff() || _complete()) return;
    if (_pcmActive) {
      final active = _active, overlap = pcmOverlap;
      if (active is PcmSpliceDeck && active.isPcmMix && active.playing &&
          active.state == ProcessingState.ready && overlap != null &&
          overlap >= const Duration(seconds: 3)) {
        mixedIncoming.value = _plan?.source;
      }
      return;
    }
    if (_pcmSwitching) return;
    final plan = _plan;
    if (plan == null || !_wanted || !_active.playing) return;
    final left = _remaining();
    if (left == null || left <= Duration.zero) return;
    if (!_starting && left < const Duration(milliseconds: 250)) return;
    final sectionLeft = plan.section == null ? null : plan.section!.start-_active.position;
    if (!enableSmart && !_prepared && !_preloading &&
        (sectionLeft == null || sectionLeft <= const Duration(seconds: 3))) {
      unawaited(_cancelPlan());
      return;
    }
    final preloadSection = sectionLeft != null && sectionLeft > const Duration(seconds: 3) &&
        sectionLeft <= const Duration(seconds: 25);
    if (!_preloading && !_prepared &&
        (preloadSection || left <= plan.overlap + Duration(seconds: _canPcm(plan) ? (plan.trimQuietOutro ? 36 : 25) : 6)) &&
        _active.state == ProcessingState.ready) {
      unawaited(_preload(plan, _generation));
      return;
    }
    final spare = _spare;
    if (!_prepared || spare == null) return;
    if (_pcmReady && spare is PcmSpliceDeck && _pcmStart != null) {
      if (_active.position >= _pcmStart!) _startPcm(spare, plan);
      return;
    }
    final length = _plannedLength(spare, plan);
    if (length < const Duration(milliseconds: 250)) return;
    if (!_starting) {
      if (left <= length && left >= const Duration(milliseconds: 250) &&
          _active.state == ProcessingState.ready) {
        _startSpare(spare, plan);
      }
      return;
    }
    // A stall in either deck must not let one track race ahead of the other
    // or mute the current recording. Drop the smart plan and use direct join.
    if (_active.state != ProcessingState.ready ||
        spare.state != ProcessingState.ready) {
      unawaited(_cancelPlan());
      return;
    }
    if (!spare.playing || spare.position <= Duration.zero) return;
    if (_fadeStart == null) {
      _fadeStart = _active.position;
      _fadeLength = left;
      debugPrint('YamPlayback overlap requestedMs=${plan.overlap.inMilliseconds} '
          'remainingMs=${left.inMilliseconds} incomingMs=${spare.position.inMilliseconds}');
    }
    final elapsed = _active.position - _fadeStart!;
    final mix = (elapsed.inMilliseconds / math.max(1, _fadeLength.inMilliseconds)).clamp(0.0, 1.0);
    _levels(mix);
  }

  @override
  Future<void> open(AudioSource source, Duration position) async {
    _lastSectionHandoff = false;
    final cleanup = _cancelPlan();
    final generation = _generation;
    await cleanup;
    if (!_closed && generation == _generation) {
      _resetClock(source, position);
      _clockFailed = false;
      _recoveryReason = null;
      _seeking = false;
      await _active.open(source, position);
    }
  }

  @override
  Future<void> play() async {
    if (_closed) return;
    _wanted = true;
    _resumeAfterInterruption = false;
    final request = ++_playRequest;
    await _pauseWork;
    if (_closed || !_wanted || request != _playRequest) return;
    final session = _session;
    if (session != null && !await session.activate()) {
      if (request == _playRequest) {
        _wanted = false;
        _changes.add(null);
      }
      return;
    }
    if (_closed || !_wanted || request != _playRequest) {
      if (session != null && !_wanted) await _quiet(session.deactivate());
      return;
    }
    if (_starting && !_pcmSwitching && !_pcmActive && _spare != null) {
      final spare = _spare!;
      final generation = _generation;
      _fadeTimer ??= Timer.periodic(const Duration(milliseconds: 50), (_) => _tick());
      unawaited(spare.play().catchError((Object _) {
        if (generation == _generation) unawaited(_cancelPlan());
      }));
    }
    _resetClock(_active.activeSource, _active.position);
    _watchClock();
    await _active.play();
  }

  Future<void> _pauseBoth() async {
    _wanted = false;
    _clockTimer?.cancel();
    _playRequest++;
    _fadeTimer?.cancel();
    _fadeTimer = null;
    final spare = _spare;
    final pending = Future.wait([_active.pause(), if (spare != null) spare.pause()]).then<void>((_) {});
    _pauseWork = _quiet(pending);
    await pending;
  }

  @override
  Future<void> pause() async {
    _resumeAfterInterruption = false;
    await _pauseBoth();
  }

  void _interrupt(AudioInterruptionEvent event) {
    if (_closed) return;
    if (event.type == AudioInterruptionType.duck) {
      _duck = event.begin ? .5 : 1;
      if (_starting && !_pcmActive && !_pcmSwitching && _fadeStart != null) {
        _tick();
      } else {
        unawaited(_quiet(_active.gain(_duck)));
      }
      return;
    }
    if (event.begin) {
      _resumeAfterInterruption = event.type == AudioInterruptionType.pause && _wanted && _active.playing;
      unawaited(_quiet(_pauseBoth()));
    } else {
      final resume = _resumeAfterInterruption && event.type == AudioInterruptionType.pause;
      _resumeAfterInterruption = false;
      if (resume) unawaited(_quiet(play()));
    }
  }

  @override
  Future<void> seek(Duration position) async {
    // Cancel any half-heard standby. The same candidate can be prepared from
    // zero again when the new position genuinely reaches its transition.
    final interruptedSwitch = _pcmSwitching;
    final cleanup = _cancelPlan(retain: true);
    final generation = _generation;
    // Don't preload the cancelled candidate while the seek is in progress.
    _preloading = true;
    _seeking = true;
    try {
      await cleanup;
      if (!_closed && generation == _generation) {
        await _active.seek(position);
        if (interruptedSwitch && _wanted && !_active.playing && generation == _generation) {
          unawaited(_quiet(_active.play()));
        }
      }
    } finally {
      if (generation == _generation) {
        _resetClock(_active.activeSource, position, seekGrace: true);
        _seeking = false;
        _preloading = false;
        _tick();
      }
    }
  }

  @override
  Future<void> stop() async {
    _wanted = false;
    _clockTimer?.cancel();
    _resumeAfterInterruption = false;
    _playRequest++;
    _duck = 1;
    final cleanup = _cancelPlan();
    await _active.stop();
    await cleanup;
    final session = _session;
    if (session != null && !_wanted) await _quiet(session.deactivate());
  }

  Future<void> close() async {
    if (_closed) return;
    await stop();
    _closed = true;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _active.close();
    if (_spare != null) await _spare!.close();
    await _changes.close();
    await _errors.close();
    await _positions.close();
    mixedIncoming.dispose();
  }
}
