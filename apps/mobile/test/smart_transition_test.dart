import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:yam/data/client.dart';
import 'package:yam/data/device.dart';
import 'package:yam/data/models.dart';
import 'package:yam/data/transitions.dart';
import 'package:yam/playback/output.dart';
import 'package:yam/playback/player.dart';
import 'package:yam/playback/smart_transition.dart';

import 'helpers.dart';

Song _song(int id, {Json changes = const {}}) => Song.fromJson({
  ...tone(id).toJson(),
  'duration': 30,
  'bpm': 120,
  'musical_key': 'C major',
  'pulse': .8,
  'energy': .5,
  'loudness_db': -18,
  ...changes,
});

class _Deck extends TestGaplessOutput implements FadeDeck {
  @override
  Duration? duration = const Duration(seconds: 30);
  double level = 1;
  bool failOpen = false;
  int starts = 0, stops = 0;
  final gains = <double>[];
  @override
  Future<void> gain(double volume) async {
    level = volume;
    gains.add(volume);
  }

  @override
  Future<void> open(AudioSource source, Duration position) async {
    if (failOpen) throw StateError('Standby could not load');
    await super.open(source, position);
  }

  @override
  Future<void> play() async {
    starts++;
    await super.play();
  }

  @override
  Future<void> stop() async {
    stops++;
    await super.stop();
  }

  void at(double seconds) {
    position = Duration(milliseconds: (seconds * 1000).round());
    updates.add(null);
  }

  @override
  Future<void> close() async => dispose();
}

// Only fake the native renderer/playlist itself: exercise the real
// DeckMixer and YamPlayer queue, controls and accounting around that boundary.
class _PcmDeck extends _Deck implements PcmSpliceDeck {
  _PcmDeck(this.onStart);
  final void Function() onStart;
  bool mixed = false, failRender = false;
  Duration overlap = Duration.zero, trim = Duration.zero;
  Duration? mixStart;
  bool trimRequested = false;
  AudioSource? incoming;
  Completer<void>? renderGate, seamPauseGate;
  int renderToken = 0, renders = 0, cancels = 0;
  @override
  bool get supportsPcmSplice => true;
  @override
  bool get isPcmMix => mixed;
  @override
  Duration? get pcmMixStart => mixed ? mixStart : null;
  @override
  void cancelPcmPreparation() { renderToken++; cancels++; }
  @override
  Future<bool> preparePcmSplice(AudioSource outgoing, Duration outgoingDuration,
      AudioSource incoming, Duration overlap, {bool trimQuietOutro = false}) async {
    renders++;
    trimRequested = trimQuietOutro;
    final token = ++renderToken;
    await renderGate?.future;
    if (token != renderToken || failRender) return false;
    this.incoming = incoming;
    this.overlap = overlap;
    mixed = true;
    source = outgoing;
    mixStart = outgoingDuration - overlap - (trimQuietOutro ? trim : Duration.zero);
    position = mixStart!;
    updates.add(null);
    return true;
  }
  @override
  Future<void> seekPcmOffset(Duration offset) async {
    expect(mixed, isTrue);
    position = mixStart! + offset;
  }
  @override
  Future<void> play() async { if (mixed) onStart(); await super.play(); }
  @override
  Future<void> pause() async {
    final gate = seamPauseGate;
    seamPauseGate = null;
    await gate?.future;
    await super.pause();
  }
  @override
  Future<void> open(AudioSource source, Duration position) async {
    mixed = false; incoming = null;
    await super.open(source, position);
  }
  @override
  Future<void> stop() async { mixed = false; incoming = null; await super.stop(); }
  @override
  Future<void> seek(Duration position) async {
    mixed = false; incoming = null;
    await super.seek(position);
  }
  @override
  Future<bool> prepareNext(AudioSource current, AudioSource? next) async {
    mixed = false; incoming = null;
    return super.prepareNext(current, next);
  }
  void pcmAdvance() {
    expect(mixed, isTrue);
    mixed = false;
    source = incoming;
    incoming = null;
    position = overlap;
    updates.add(null);
  }
}

class _SectionDeck extends _PcmDeck implements DjSectionSpliceDeck {
  _SectionDeck() : super(() {});
  int sectionRenders = 0;
  bool rejectSection = false, gaplessCapable = true;
  @override
  bool get supportsGapless => gaplessCapable;
  @override
  Future<bool> prepareDjSectionSplice(AudioSource outgoing,
      Duration outgoingDuration, AudioSource incoming, DjSection section) {
    sectionRenders++;
    if (rejectSection) return Future.value(false);
    return preparePcmSplice(outgoing,section.end,incoming,section.overlap);
  }
}

class _SectionApi extends YamClient {
  _SectionApi() : super(Uri.parse('https://yam.example'));
  final sent = <(String,String,Json)>[];
  @override
  Future<Json> send(String path,{String method = 'POST',Json data = const {}}) async {
    sent.add((path,method,data));
    if (path == 'dj') {
      return {'tracks':[1,2,3,4],
        if (data['sections'] == true) 'preparation': {'ready': 2, 'pending': 2, 'total': 4}};
    }
    if (path == 'dj/plan' && data['sections'] == true) {
      return {'current':1,'ranked':[{
        'id':2,'sourceVersion':'a'*64,'targetVersion':'b'*64,
        'sourceETag':'"1-2"','targetETag':'"3-4"',
        'candidates':[{'start':100.0,'end':102.5}],
      }]};
    }
    if (path == 'dj/plan') {
      return {'current':data['current'],'ranked':[
        for(final id in data['choices'] as List) {'id':id,'reasons':[]},
      ]};
    }
    return {'play':sent.length,'revision':'revision'};
  }
}

class _Focus implements PlaybackSession {
  final events = StreamController<AudioInterruptionEvent>.broadcast();
  final unplugged = StreamController<void>.broadcast();
  int activations = 0, deactivations = 0;
  bool allowed = true;
  @override
  Future<bool> activate() async {
    activations++;
    return allowed;
  }

  @override
  Future<void> deactivate() async { deactivations++; }
  @override
  Stream<AudioInterruptionEvent> get interruptions => events.stream;
  @override
  Stream<void> get noisy => unplugged.stream;
  Future<void> close() async {
    await events.close();
    await unplugged.close();
  }
}

class _Files extends DeviceFiles {
  _Files(super.base, super.profileKey);
  final cached = <int, File>{};
  @override
  File? audio(int id) => cached[id];
}

class _Api extends YamClient {
  _Api() : super(Uri.parse('https://yam.example'));
  final sent = <(String, Json)>[];
  @override
  Future<Json> send(String path, {String method = 'POST', Json data = const {}}) async {
    sent.add((path, data));
    return {'play': sent.length, 'revision': 'revision'};
  }
}

Future<void> settle() async {
  for (int i = 0; i < 10; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 3));
  }
}

class _Fixture {
  _Fixture({this.watchInterval = const Duration(seconds: 1), this.stallTimeout = const Duration(seconds: 12), this.pcm = false});
  final Duration watchInterval, stallTimeout;
  final bool pcm;
  bool failPcm = false;
  Duration quietTrim = Duration.zero;
  Completer<void>? renderGate;
  final decks = <_Deck>[];
  final focus = _Focus();
  bool failStandby = false;
  late final mixer = DeckMixer(() {
    final deck = (pcm ? _PcmDeck(() { expect(decks.where((d) => d.playing), isEmpty); })
        : _Deck())..failOpen = failStandby && decks.isNotEmpty;
    if (deck is _PcmDeck && decks.isNotEmpty) {
      deck.failRender = failPcm;
      deck.trim = quietTrim;
      deck.renderGate = renderGate;
    }
    decks.add(deck);
    return deck;
  }, enableSmart: true, session: focus, clockWatchInterval: watchInterval, readyStallTimeout: stallTimeout);
  late final YamPlayer player = YamPlayer(mixer);
  late Directory folder;
  late _Files files;
  final api = _Api();
  final songs = [_song(1), _song(2), _song(3, changes: {'bpm': null})];
  final profile = Profile.fromJson({'name': 'Smart', 'profileKey': 'c' * 32});

  Future<void> start({bool offline = false, bool eq = false, bool smart = true, bool gapless = false}) async {
    folder = await Directory.systemTemp.createTemp('yam-smart-test');
    files = _Files(folder, profile.key);
    if (offline) {
      for (final song in songs) {
        files.cached[song.id] = await File('${folder.path}/${song.id}.wav').writeAsBytes([0]);
      }
    }
    if (eq) profile.eq = CurveSettings(true, List.filled(10, 0));
    player.attach(offline ? null : api, files, profile, Catalogue(songs));
    if (smart) player.applyPolicy('mix:test', const TransitionPolicy(TransitionPreset.auto));
    player.setGapless(gapless);
    await player.start(songs, 0, 'mix:test');
    await settle();
  }

  Future<void> beginMix() async {
    final out = decks.first;
    out.at(20); // exactly fade length + 6s before end
    await settle();
    expect(decks, hasLength(2));
    final into = decks.last;
    expect(into.level, 0);
    expect(into.playing, isFalse);
    out.at(26);
    await settle();
    expect(into.playing, isTrue);
    into.at(.1);
    out.at(26.1);
    await settle();
    into.at(2.1);
    out.at(28.1);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await settle();
  }

  Future<void> close() async {
    await player.stop();
    await mixer.close();
    player.dispose();
    await focus.close();
    api.close();
    await folder.delete(recursive: true);
  }
}

void main() {
  for (final sectionOnly in [false,true]) {
  for(final mode in ['handoff','reject','seek']) {
    test('Experimental native DJ uses measured PCM boundary with safe fallback: $mode sectionOnly=$sectionOnly', () async {
      final decks = <_SectionDeck>[];
      final mixer = DeckMixer(() {
        final deck = _SectionDeck()..duration=const Duration(seconds:220)..gaplessCapable=!sectionOnly;
        if (decks.isNotEmpty && mode=='reject') deck.rejectSection=true;
        decks.add(deck);
        return deck;
      },enableSmart:!sectionOnly,enableDjSections:true);
      final player = YamPlayer(mixer), api = _SectionApi();
      final dir = await Directory.systemTemp.createTemp('yam-section-test');
      final songs = List.generate(4,(i)=>_song(i+1,changes:{'duration':220}));
      final catalogue = Catalogue(songs);
      player.attach(api,DeviceFiles(dir,'c'*32),
        Profile.fromJson({'name':'Experimental','profileKey':'c'*32}),catalogue);
      addTearDown(() async {
        await player.stop();
        player.dispose();
        api.close();
        await dir.delete(recursive:true);
      });
      final preview = await player.previewDj('auto',catalogue,earlyTransitions:true);
      expect(api.sent.any((r)=>r.$1=='dj'&&r.$3['sections']==true),isTrue);
      expect(preview.preparationStatus, contains('2 of 4 tracks analyzed'));
      await player.startDj('auto',catalogue,preview:preview,mixTransitions:true,earlyTransitions:true);
      await settle();
      expect(player.djEarlySections,isTrue);
      expect(player.supportsSmartTransitions,!sectionOnly);
      expect(player.supportsGapless,!sectionOnly);
      expect(api.sent.any((r)=>r.$1=='dj/plan'&&r.$3['sections']==true),isTrue);
      player.djFeedback();
      await settle();
      expect(api.sent.any((r)=>r.$1=='dj/plan'&&r.$3['sections']==false&&
        r.$3['rankSections']==true&&r.$3['current']==2),isTrue);
      expect(player.nextTrack?.id,2);
      final old=decks.first;
      old.at(77);
      await settle();
      expect(decks,hasLength(2));
      final spare=decks.last;
      expect(spare.sectionRenders,1);
      expect(old.playing,isTrue);
      if (mode=='reject') {
        old.at(100);
        await settle();
        expect(old.playing,isTrue);
        expect(player.current?.id,1);
        expect(spare.mixed,isFalse);
      } else if (mode=='seek') {
        await player.seek(const Duration(seconds:140));
        await settle();
        expect(player.current?.id,1);
        expect(old.playing,isTrue);
        expect(spare.playing,isFalse);
      } else {
        expect(spare.mixed,isTrue);
        expect(spare.mixStart,const Duration(seconds:100));
        old.at(100);
        await settle();
        expect(old.playing,isFalse);
        expect(spare.playing,isTrue);
        expect(player.current?.id,1);
        spare.pcmAdvance();
        await settle();
        expect(player.current?.id,2);
        expect(player.position,const Duration(milliseconds:2500));
        expect(api.sent.where((r)=>r.$2=='PUT'&&r.$3['outcome']!=null),isEmpty);
      }
    });
  }
  }

  test('Finite PCM splice advances exactly once at native clip boundary', () async {
    final f = _Fixture(pcm: true);
    await f.start(offline: true);
    addTearDown(f.close);
    final old = f.decks.first as _PcmDeck;
    old.at(8);
    await settle();
    final into = f.decks.last as _PcmDeck;
    expect(into.renders, 1);
    expect(old.playing, isTrue);
    expect(into.playing, isFalse);
    expect(into.mixed, isTrue);
    expect(f.player.crossfadeIncoming, isNull);
    final outgoing = f.player.current;
    old.at(26);
    await settle();
    expect(old.playing, isFalse);
    expect(into.playing, isTrue);
    expect(f.player.current, outgoing);
    expect(f.player.crossfadeIncoming?.id, 2);
    expect(f.player.position, const Duration(seconds: 26));
    await f.player.pause();
    expect(into.playing, isFalse);
    expect(f.player.crossfadeIncoming?.id, 2); // Pausing preserves the visual blend.
    await f.player.play();
    await settle();
    expect(old.playing, isFalse);
    expect(into.playing, isTrue);
    into.at(29.8);
    await settle();
    expect(f.player.current, outgoing);
    into.pcmAdvance();
    await settle();
    expect(f.player.current?.id, 2);
    expect(f.player.crossfadeIncoming, isNull);
    expect(f.player.position, const Duration(seconds: 4));
    expect(f.player.order.index, 1);
    expect(old.playing, isFalse);
    expect(into.playing, isTrue);
    // Reuse the retired deck for the next pair, starting 1 second before
    // the end because the third track has no measured tempo.
    into.at(29);
    await settle();
    expect(into.playing, isFalse);
    expect(old.playing, isTrue);
    expect(f.player.current?.id, 2);
    old.pcmAdvance();
    await settle();
    expect(f.player.current?.id, 3);
    expect(f.player.order.index, 2);
    expect(f.player.position, const Duration(seconds: 1));
  });

  test('Only Auto + Gapless requests a verified quiet trim and keeps logical media time', () async {
    final f = _Fixture(pcm: true)..quietTrim = const Duration(seconds: 5);
    await f.start(offline: true, gapless: true);
    addTearDown(f.close);
    final old = f.decks.first as _PcmDeck;
    await settle();
    final into = f.decks.last as _PcmDeck;
    expect(into.trimRequested, isTrue);
    expect(into.pcmMixStart, const Duration(seconds: 21));
    expect(f.mixer.pcmOverlap, const Duration(seconds: 4));
    old.at(20.8);
    await settle();
    expect(old.playing, isTrue);
    old.at(21.05);
    await settle();
    expect(old.playing, isFalse);
    expect(into.playing, isTrue);
    expect(f.player.current?.id, 1);
    expect(f.player.position, const Duration(milliseconds: 21050));
    expect(f.player.current?.duration, const Duration(seconds: 30));
    await f.player.pause();
    expect(into.playing, isFalse);
    await f.player.play();
    into.at(24.8);
    await settle();
    expect(f.player.current?.id, 1);
    into.pcmAdvance();
    await settle();
    expect(f.player.current?.id, 2);
    expect(f.player.position, const Duration(seconds: 4));
    expect(f.player.order.index, 1);
  });

  test('Fixed fades, Auto without Gapless, and disabled transitions never trim', () async {
    for (final (preset, gapless) in [(TransitionPreset.auto, false),
        (TransitionPreset.custom, true), (TransitionPreset.fade, true),
        (TransitionPreset.off, true)]) {
      final f = _Fixture(pcm: true)..quietTrim = const Duration(seconds: 5);
      await f.start(offline: true, smart: false, gapless: gapless);
      try {
        f.player.applyPolicy(f.player.listKey,
            TransitionPolicy(preset, const Duration(seconds: 4)));
        final old = f.decks.first as _PcmDeck;
        old.at(8);
        await settle();
        if (preset == TransitionPreset.off) {
          expect(f.decks, hasLength(1));
        } else {
          final into = f.decks.last as _PcmDeck;
          expect(into.trimRequested, isFalse);
          expect(into.pcmMixStart, const Duration(seconds: 26));
        }
      } finally { await f.close(); }
    }
  });

  test('A failed quiet-outro render keeps original song and natural boundary', () async {
    final f = _Fixture(pcm: true)..quietTrim = const Duration(seconds: 5)..failPcm = true;
    await f.start(offline: true, gapless: true);
    addTearDown(f.close);
    final old = f.decks.first as _PcmDeck;
    await settle();
    final into = f.decks.last as _PcmDeck;
    expect(into.trimRequested, isTrue);
    expect(into.mixed, isFalse);
    old.at(21);
    await settle();
    expect(old.playing, isTrue);
    expect(into.playing, isFalse);
    expect(f.player.current?.id, 1);
    old.at(26);
    await settle();
    expect(f.player.current?.id, 1);
    old.complete();
    await settle();
    expect(f.player.current?.id, 2);
  });

  test('Authenticated original PCM staging keeps logical stream identity across a join', () async {
    final f = _Fixture(pcm: true);
    await f.start();
    addTearDown(f.close);
    final old = f.decks.first as _PcmDeck;
    final original = old.activeSource;
    expect(original, isA<YamSource>());
    old.at(8);
    await settle();
    final into = f.decks.last as _PcmDeck;
    final next = into.incoming;
    expect(next, isA<YamSource>());
    expect(into.renders, 1);
    expect(old.playing, isTrue);
    old.at(26);
    await settle();
    expect(f.mixer.activeSource, same(original));
    expect(old.playing, isFalse);
    expect(into.playing, isTrue);
    into.pcmAdvance();
    await settle();
    expect(f.mixer.activeSource, same(next));
    expect(f.player.current?.id, 2);
    expect(f.player.position, const Duration(seconds: 4));
    expect(f.player.order.index, 1);
  });

  test('Finite PCM explicit seek cancels a committed clip at original song position', () async {
    final f = _Fixture(pcm: true);
    await f.start(offline: true);
    addTearDown(f.close);
    final old = f.decks.first as _PcmDeck;
    old.at(8);
    await settle();
    final into = f.decks.last as _PcmDeck;
    old.at(26);
    await settle();
    expect(into.mixed, isTrue);
    await f.player.seek(const Duration(seconds: 10));
    await settle();
    expect(f.player.current?.id, 1);
    expect(f.player.position, const Duration(seconds: 10));
    expect(into.mixed, isFalse);
    expect(into.playing, isTrue);
    expect(old.playing, isFalse);
  });

  test('Pause during the PCM seam leaves the original selected and can resume', () async {
    final f = _Fixture(pcm: true);
    await f.start(offline: true);
    addTearDown(f.close);
    final old = f.decks.first as _PcmDeck;
    old.at(8);
    await settle();
    final into = f.decks.last as _PcmDeck;
    final gate = old.seamPauseGate = Completer<void>();
    old.at(26);
    await settle();
    expect(f.mixer.transitionInProgress, isTrue);
    await f.player.pause();
    gate.complete();
    await settle();
    expect(f.mixer.transitionInProgress, isFalse);
    expect(into.playing, isFalse);
    expect(f.player.current?.id, 1);
    await f.player.play();
    await settle();
    expect(old.playing, isTrue);
    expect(f.player.current?.id, 1);
  });

  test('Finite PCM queue edit retracts an already staged successor', () async {
    final f = _Fixture(pcm: true);
    await f.start(offline: true);
    addTearDown(f.close);
    final old = f.decks.first as _PcmDeck;
    old.at(8);
    await settle();
    final into = f.decks.last as _PcmDeck;
    expect(into.mixed, isTrue);
    await f.player.remove(1);
    await settle();
    expect(f.player.current?.id, 1);
    expect(old.playing, isTrue);
    expect(into.playing, isFalse);
    // Editing the list clears its policy scope, so the former PCM candidate
    // must not play at all. The new successor starts at zero on native EOF.
    old.at(29);
    await settle();
    expect(into.playing, isFalse);
    expect(f.player.current?.id, 1);
    old.complete();
    await settle();
    expect(f.player.current?.id, 3);
    expect(f.player.position, Duration.zero);
  });

  test('Finite PCM render failure cannot interrupt active song', () async {
    final f = _Fixture(pcm: true)..failPcm = true;
    await f.start(offline: true);
    addTearDown(f.close);
    final old = f.decks.first as _PcmDeck;
    old.at(8);
    await settle();
    final into = f.decks.last as _PcmDeck;
    expect(into.renders, 1);
    expect(into.mixed, isFalse);
    expect(f.player.crossfadeIncoming, isNull);
    expect(old.playing, isTrue);
    expect(old.level, 1);
    expect(into.playing, isFalse);
  });

  test('Finite PCM stale render is cancelled on manual skip', () async {
    final f = _Fixture(pcm: true)..renderGate = Completer<void>();
    await f.start(offline: true);
    addTearDown(f.close);
    final old = f.decks.first as _PcmDeck;
    old.at(8);
    await settle();
    final into = f.decks.last as _PcmDeck;
    expect(into.renders, 1);
    await f.player.skipToQueueItem(2);
    f.renderGate!.complete();
    await settle();
    expect(f.player.current?.id, 3);
    expect(into.cancels, greaterThan(0));
    expect(into.playing, isFalse);
    expect(into.mixed, isFalse);
  });

  test('Measured beat phase adjusts Auto and quiet edges without changing Custom', () {
    final a = _song(1), b = _song(2);
    const settings = SmartPreferences(maxSeconds: 6);
    final base = smartOverlap(a, b, preferences: settings);
    const outgoing = EdgeTiming(0, EdgeBeat(.5, .04, .9));
    const incoming = EdgeTiming(0, EdgeBeat(.5, .25, .94));
    expect(refineSmartOverlap(base, a, b, outgoing, incoming, settings),
      const Duration(milliseconds: 4210));
    // Timing data is optional; a mismatched/invalid grid never masquerades
    // as synchronized playback.
    expect(refineSmartOverlap(base, a, b, null, incoming, settings), base);
    expect(refineSmartOverlap(base, a, b, outgoing,
      const EdgeTiming(0, EdgeBeat(.6, .25, .9)), settings), base);
    expect(refineSmartOverlap(const Duration(milliseconds: 650), a, b,
      const EdgeTiming(1, null), const EdgeTiming(2, null), settings),
      const Duration(milliseconds: 3600));
    expect(refineSmartOverlap(base, a, b,
      const EdgeTiming(4, null), const EdgeTiming(4, null), settings),
      const Duration(seconds: 6));
    expect(EdgeTiming.parse({'quiet': 1, 'beat': {'period': .5, 'phase': .2, 'confidence': .2}})?.beat,
      isNull);
    expect(blendGains(0).$1, 1);
    expect(blendGains(.5).$1, closeTo(.625, .00001));
    expect(blendGains(.5).$2, closeTo(.625, .00001));
    expect(blendGains(1).$2, 1);
    for (var i=0; i<=100; i++) {
      final (x,y) = blendGains(i/100);
      expect(x+y, lessThanOrEqualTo(1.25000001));
    }
  });

  test('Real planner uses a measured Auto edge without affecting list-wide Custom', () async {
    final f = _Fixture();
    f.player.transitionWaveform = (song, edge, key) async =>
        WaveformEnvelope.parse({'edge': edge, 'duration': 12, 'peaks': [.3],
          'timing': {'quiet': 0, 'beat': {'period': .5,
            'phase': edge == 'outro' ? .04 : .25, 'confidence': .94}}}, edge);
    await f.start();
    addTearDown(f.close);
    final out = f.decks.first;
    out.at(19.9);
    await settle();
    expect(f.decks, hasLength(2));
    final into = f.decks.last;
    out.at(25.7);
    await settle();
    expect(into.playing, isFalse);
    out.at(25.8);
    await settle();
    expect(into.playing, isTrue); // 4.21s, not metadata-only 4s
  });

  test('Smart planner preserves cached precision and matches the web fallback rules', () {
    final a = _song(1);
    Song b(Json changes) => _song(2, changes: changes);
    expect(smartOverlap(a, b({})), const Duration(seconds: 4));
    expect(smartOverlap(a, b({'musical_key': 'A minor'})), const Duration(seconds: 4));
    expect(smartOverlap(a, b({'musical_key': null})), const Duration(seconds: 2));
    expect(smartOverlap(a, b({'musical_key': 'F# major'})), const Duration(milliseconds: 650));
    expect(smartOverlap(a, b({'bpm': 75})), const Duration(milliseconds: 650));
    expect(smartOverlap(a, b({'energy': .99})), const Duration(milliseconds: 650));
    expect(smartOverlap(a, b({'loudness_db': -35})), const Duration(milliseconds: 650));
    expect(smartOverlap(a, b({'pulse': .1})), const Duration(seconds: 1));
    expect(smartOverlap(a, b({'analysis_failed': 1})), const Duration(seconds: 1));
    expect(smartOverlap(a, a), Duration.zero);
    final precise = b({'bpm': 121.4});
    final restored = Song.fromJson(precise.toJson());
    expect(restored.tempo, 121.4);
    expect(restored.pulse, .8);
    expect(restored.loudnessDb, -18);
  });

  test('Global Smart strength and cap scale compatible beat groups but preserve fallbacks', () {
    final a = _song(1), b = _song(2);
    const gentle = SmartPreferences(strength: SmartStrength.gentle, maxSeconds: 10);
    const strong = SmartPreferences(strength: SmartStrength.strong, maxSeconds: 10);
    expect(smartOverlap(a, b, preferences: gentle), const Duration(seconds: 2));
    expect(smartOverlap(a, b), const Duration(seconds: 4));
    expect(smartOverlap(a, b, preferences: strong), const Duration(seconds: 8));
    expect(smartOverlap(a, b, preferences: const SmartPreferences(strength: SmartStrength.strong, maxSeconds: 1)), const Duration(seconds: 1));
    expect(smartOverlap(a, _song(2, changes: {'bpm': 75}), preferences: strong), const Duration(milliseconds: 650));
    expect(smartOverlap(a, _song(2, changes: {'bpm': null}), preferences: strong), const Duration(seconds: 1));
    expect(SmartPreferences.parse({'strength': 'unknown', 'maxSeconds': 99}).maxSeconds, 6);
  });

  test('Actual native global Strong overlap is capped; pair override takes priority', () async {
    final f = _Fixture();
    await f.start(offline: true);
    addTearDown(f.close);
    final player = f.player, out = f.decks.first;
    player.applyPolicy(player.listKey, TransitionPolicy(TransitionPreset.auto, const Duration(seconds: 4), const SmartPreferences(strength: SmartStrength.strong, maxSeconds: 10)));
    await settle();
    out.at(16);
    await settle();
    expect(f.decks, hasLength(2));
    final into = f.decks.last;
    out.at(21);
    await settle();
    expect(into.playing, isFalse);
    // Set smaller global cap while standby is ready, prior to audible join.
    player.applyPolicy(player.listKey, TransitionPolicy(TransitionPreset.auto, const Duration(seconds: 4), const SmartPreferences(strength: SmartStrength.strong, maxSeconds: 1)));
    await settle();
    out.at(22);
    await settle();
    expect(into.playing, isFalse);
    player.applyPolicy(player.listKey,
      const TransitionPolicy(TransitionPreset.custom, Duration(seconds: 3)));
    await settle();
    out.at(27);
    await settle();
    expect(into.playing, isTrue); // custom 3s override ignores global 1s cap
    // A settings change during an audible fade affects future adaptive pairs only.
    player.applyPolicy(player.listKey, TransitionPolicy(TransitionPreset.auto, const Duration(seconds: 4), const SmartPreferences(strength: SmartStrength.gentle, maxSeconds: 1)));
    await settle();
    expect(out.playing && into.playing, isTrue);
    into.at(3);
    out.complete();
    await settle();
    expect(player.current!.id, 2);
    expect(player.position, const Duration(seconds: 3));
    expect(player.policy.preferences.maxSeconds, 1);
  });

  test('Custom uses its native fade across consecutive joins', () async {
    final f = _Fixture();
    await f.start(offline: true, smart: false);
    addTearDown(f.close);
    final player = f.player, out = f.decks.first;
    player.applyPolicy(player.listKey,
      const TransitionPolicy(TransitionPreset.custom, Duration(seconds: 8)));
    await settle();
    expect(player.policy.preset, isNot(TransitionPreset.auto));
    expect(player.gapless, isFalse);
    out.at(16);
    await settle();
    expect(f.decks, hasLength(2));
    final into = f.decks.last;
    expect(into.playing, isFalse);
    out.at(21);
    await settle();
    expect(into.playing, isFalse);
    out.at(22);
    await settle();
    expect(into.playing, isTrue);
    into.at(.1);
    out.at(22.1);
    await settle();
    into.at(4.1);
    out.at(26.1);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await settle();
    expect(out.level, closeTo(.625, .08));
    expect(into.level, closeTo(.625, .08));
    expect(player.current!.id, 1);
    into.at(8);
    out.complete();
    await settle();
    expect(player.current!.id, 2);
    expect(player.position, const Duration(seconds: 8));
    expect(into.level, 1);
    expect(player.policy.preset, isNot(TransitionPreset.auto));
    expect(() => player.applyPolicy("1:2", TransitionPolicy.off), throwsA(isA<Failure>()));
    final startCount = out.starts;
    into.at(29);
    await settle();
    expect(out.starts, startCount + 1); // The next join inherits the same duration.
    out.at(1);
    into.complete();
    await settle();
    expect(player.current!.id, 3);
    expect(player.position, const Duration(seconds: 1));
  });

  test('Auto and fixed changes replan the list without interrupting an audible join', () async {
    final f = _Fixture();
    await f.start(smart: false);
    addTearDown(f.close);
    final player = f.player, out = f.decks.first;
    player.applyPolicy(player.listKey,
      const TransitionPolicy(TransitionPreset.auto, Duration(seconds: 1)));
    await settle();
    out.at(20); // cached metadata gives Auto 4 seconds
    await settle();
    expect(f.decks, hasLength(2));
    final into = f.decks.last;
    player.applyPolicy(player.listKey,
      const TransitionPolicy(TransitionPreset.fade, Duration(seconds: 2)));
    await settle();
    out.at(26);
    await settle();
    expect(into.playing, isFalse);
    out.at(28);
    await settle();
    expect(into.playing, isTrue);
    // Already-started overlap must finish safely even if the user resets
    // the saved pair while listening. The preference is removed for later.
    expect(player.applyPolicy(player.listKey, TransitionPolicy.off), isFalse);
    await settle();
    expect(out.playing && into.playing, isTrue);
    expect(player.policy.enabled, isFalse);
    expect(player.current!.id, 1);
    into.at(2);
    out.complete();
    await settle();
    expect(player.current!.id, 2);
    expect(into.playing, isTrue);
    expect(into.level, 1);
  });

  test('A true dual-deck overlap keeps position/history until native outgoing completion', () async {
    final f = _Fixture();
    await f.start();
    addTearDown(f.close);
    expect(f.decks, hasLength(1)); // no extra decoder on a long song
    expect(f.focus.activations, 1);
    await f.beginMix();
    final a = f.decks.first, b = f.decks.last;
    expect(a.playing && b.playing, isTrue);
    expect(a.level, closeTo(.625, .08));
    expect(b.level, closeTo(.625, .08));
    expect(a.level + b.level, closeTo(1.25, .001));
    expect(f.player.current!.id, 1);
    expect(f.player.position.inMilliseconds, 28100);
    expect(f.player.mediaItem.value?.id, '1');
    expect(f.api.sent.where((r) => r.$2['outcome'] == 'finish'), isEmpty);
    expect(f.focus.activations, 1); // the spare does not request focus

    await f.player.pause();
    final before = (a.level, b.level);
    expect(a.playing || b.playing, isFalse);
    await settle();
    expect((a.level, b.level), before);
    await f.player.play();
    await settle();
    expect(a.playing && b.playing, isTrue);

    // One session-level phone call pauses/resumes both native decoders.
    f.focus.events.add(AudioInterruptionEvent(true, AudioInterruptionType.pause));
    await settle();
    expect(a.playing || b.playing, isFalse);
    f.focus.events.add(AudioInterruptionEvent(false, AudioInterruptionType.pause));
    await settle();
    expect(a.playing && b.playing, isTrue);

    b.at(4);
    a.complete(); // native completion, not a deadline
    await settle();
    expect(f.player.current!.id, 2);
    expect(f.player.mediaItem.value?.id, '2');
    expect(f.player.position, const Duration(seconds: 4));
    expect(a.playing, isFalse);
    expect(b.playing, isTrue);
    expect(b.level, 1);
    expect(b.loads, 1);
    expect(f.api.sent.where((r) => r.$2['outcome'] == 'finish'), hasLength(1));
    expect(f.api.sent.where((r) => r.$1 == 'history/2' && r.$2.isEmpty), hasLength(1));

    // Headphones unplugged: all playback pauses; no spontaneous resume.
    f.focus.unplugged.add(null);
    await settle();
    expect(a.playing || b.playing, isFalse);
  });

  test('Offline overlap works and seek/manual skip cancels both decks safely', () async {
    final f = _Fixture();
    await f.start(offline: true);
    addTearDown(f.close);
    await f.beginMix();
    final a = f.decks.first, b = f.decks.last;
    expect(a.source, isNot(isA<YamSource>()));
    expect(b.source, isNot(isA<YamSource>()));
    await f.player.seek(const Duration(seconds: 5));
    await settle();
    expect(f.player.current!.id, 1);
    expect(f.player.position.inSeconds, 5);
    expect(a.playing, isTrue);
    expect(a.level, 1);
    expect(b.playing, isFalse);
    await f.beginMix();
    await f.player.skipToNext();
    await settle();
    expect(f.player.current!.id, 2);
    expect(a.playing, isTrue);
    expect(a.level, 1);
    expect(b.playing, isFalse);
    await f.player.skipToNext();
    await f.player.skipToPrevious();
    await settle();
    expect(f.player.current!.id, 2);
    expect(f.decks.where((deck) => deck.playing), hasLength(1));
    await f.player.detach();
    await settle();
    expect(f.decks.where((deck) => deck.playing), isEmpty);
    expect(f.player.policy.preset, isNot(TransitionPreset.auto));
  });

  test('Standby failure retains current audio and direct completion; EQ avoids extra deck', () async {
    final f = _Fixture()..failStandby = true;
    await f.start();
    addTearDown(f.close);
    final a = f.decks.first;
    a.at(21);
    await settle();
    expect(f.decks, hasLength(2));
    expect(f.decks.last.playing, isFalse);
    expect(f.player.current!.id, 1);
    expect(a.level, 1);
    expect(a.playing, isTrue);
    expect(f.player.problem, isNull);
    a.complete();
    await settle();
    expect(f.player.current!.id, 2);
    expect(a.loads, 2);
    expect(a.playing, isTrue);

    final eq = _Fixture();
    await eq.start(eq: true);
    addTearDown(eq.close);
    expect(eq.player.converted, isTrue);
    eq.decks.first.at(29);
    await settle();
    expect(eq.decks, hasLength(1));
  });

  test('Queue edit and standby buffering cannot commit the wrong track or mute the active song', () async {
    final f = _Fixture();
    await f.start();
    addTearDown(f.close);
    await f.beginMix();
    final a = f.decks.first, b = f.decks.last;
    b.state = ProcessingState.buffering;
    b.updates.add(null);
    await settle();
    expect(b.playing, isFalse);
    expect(a.level, 1);
    expect(f.player.current!.id, 1);
    expect(f.player.problem, isNull);
    f.player.move(2, 1);
    await settle();
    expect(f.player.order.songs[1].id, 3);
    expect(f.player.current!.id, 1);
    a.complete();
    await settle();
    expect(f.player.current!.id, 3);
    expect(f.decks.where((deck) => deck.playing), hasLength(1));
    expect(f.api.sent.where((r) => r.$2['outcome'] == 'finish'), hasLength(1));
  });

  test('Native duration mismatch never forces completion and large backwards restart recovers once', () async {
    final f = _Fixture();
    await f.start();
    addTearDown(f.close);
    final a = f.decks.first;
    a.duration = const Duration(seconds: 35); // catalogue still says 30s
    a.at(30);
    await settle();
    expect(f.player.current!.id, 1);
    expect(f.api.sent.where((r) => r.$2['outcome'] == 'finish'), isEmpty);
    a.at(34);
    await settle();
    expect(f.player.current!.id, 1);
    // A native loop/restart, not an explicit user seek.
    a.at(19);
    await settle();
    expect(f.player.current!.id, 1);
    expect(f.player.converted, isTrue);
    expect(a.loads, 2);
    expect(f.decks.where((deck) => deck.playing), hasLength(1));
    expect(f.api.sent.where((r) => r.$2['outcome'] == 'finish'), isEmpty);
    a.complete();
    await settle();
    expect(f.player.current!.id, 2);
  });

  test('Direct stream rewind after a seek recovers once with a fresh linear source, never skips', () async {
    final f = _Fixture();
    await f.start(smart: false);
    addTearDown(f.close);
    final a = f.decks.first;
    expect(f.player.gapless, isFalse);
    expect(f.player.policy.preset, isNot(TransitionPreset.auto));
    a.duration = const Duration(seconds: 50);
    a.at(25);
    await settle();
    // Simulate reported native clock jumping back to its previous seek point.
    a.at(5);
    await settle();
    expect(f.player.current!.id, 1);
    expect(f.player.converted, isTrue);
    expect(a.loads, 2);
    expect(a.source, isA<YamSource>());
    final recovery = a.source as YamSource;
    expect(recovery.convert, isTrue);
    expect(recovery.offset, const Duration(seconds: 5));
    expect(f.player.position, const Duration(seconds: 5));
    expect(f.api.sent.where((r) => r.$2['outcome'] == 'finish'), isEmpty);
    a.complete(); // Only a genuine native completion may advance.
    await settle();
    expect(f.player.current!.id, 2);
    expect(f.player.converted, isFalse);
    expect(f.api.sent.where((r) => r.$2['outcome'] == 'finish'), hasLength(1));
  });

  test('A second direct rewind in the converted recovery stops visibly without advancing', () async {
    final f = _Fixture();
    await f.start(smart: false);
    addTearDown(f.close);
    final a = f.decks.first;
    a.at(29);
    await settle();
    a.at(9);
    await settle();
    expect(f.player.converted, isTrue);
    a.duration = const Duration(seconds: 21);
    a.at(20);
    await settle();
    a.at(1);
    await settle();
    expect(f.player.current!.id, 1);
    expect(f.player.playing, isFalse);
    expect(f.player.problem, isNotNull);
    expect(a.loads, 2);
    expect(f.api.sent.where((r) => r.$2['outcome'] == 'finish'), isEmpty);
  });

  test('Explicit seek and repeat-one completion do not look like unrequested rewinds', () async {
    final f = _Fixture();
    await f.start(smart: false);
    addTearDown(f.close);
    final a = f.decks.first;
    a.at(29);
    await settle();
    await f.player.seek(const Duration(seconds: 8));
    await settle();
    expect(f.player.position, const Duration(seconds: 8));
    expect(f.player.converted, isFalse);
    expect(a.loads, 1);
    f.player.repeat(); f.player.repeat(); // repeat one
    a.complete();
    await settle();
    expect(f.player.current!.id, 1);
    expect(f.player.position, Duration.zero);
    expect(f.player.converted, isFalse);
    expect(a.loads, 2);
    expect(f.api.sent.where((r) => r.$2['outcome'] == 'finish'), hasLength(1));
  });

  test('Ready decoder stalled near native end triggers recovery; buffering or a midtrack stall does not advance', () async {
    final f = _Fixture(watchInterval: const Duration(milliseconds: 15),
      stallTimeout: const Duration(milliseconds: 100));
    await f.start(smart: false);
    addTearDown(f.close);
    final a = f.decks.first;
    a.at(10);
    await Future<void>.delayed(const Duration(milliseconds: 140));
    expect(a.loads, 1);
    a.state = ProcessingState.buffering;
    a.at(29);
    await Future<void>.delayed(const Duration(milliseconds: 140));
    expect(a.loads, 1);
    expect(f.player.current!.id, 1);
    a.state = ProcessingState.ready;
    a.at(29);
    await Future<void>.delayed(const Duration(milliseconds: 160));
    await settle();
    expect(a.loads, 2);
    expect(f.player.converted, isTrue);
    expect(f.player.current!.id, 1);
    expect(f.api.sent.where((r) => r.$2['outcome'] == 'finish'), isEmpty);
  });

  test('Completion racing a user pause does not autoplay the prepared successor', () async {
    final f = _Fixture();
    await f.start();
    addTearDown(f.close);
    await f.beginMix();
    await f.player.pause();
    final a = f.decks.first, b = f.decks.last;
    a.complete();
    await settle();
    expect(f.player.current!.id, 2);
    expect(f.player.playing, isFalse);
    expect(a.playing || b.playing, isFalse);
    await f.player.play();
    await settle();
    expect(f.player.playing, isTrue);
    expect(f.decks.where((deck) => deck.playing), hasLength(1));
  });

  test('List choices follow shuffle but never transfer to a different list of the same songs', () async {
    final f = _Fixture();
    await f.start(offline:true);
    addTearDown(f.close);
    final player=f.player;
    player.applyPolicy('playlist:6', const TransitionPolicy(TransitionPreset.fade,Duration(seconds:3)));
    expect(player.policy.preset,TransitionPreset.auto);
    await player.start(f.songs,0,'playlist:6');
    player.shuffle();
    player.repeat();
    expect(player.policy.overlap.inSeconds,3);
    await player.start(f.songs,0,'playlist:7');
    expect(player.policy.enabled,isFalse);
    await player.start(f.songs,0,'mix:test');
    expect(player.policy.preset,TransitionPreset.auto);
    await player.start(f.songs);
    expect(player.policy.enabled,isFalse);
  });

  test('Mode preference is exclusive and no second play occurs when focus denied', () async {
    final f = _Fixture();
    f.focus.allowed = false;
    await f.start();
    addTearDown(f.close);
    expect(f.player.playing, isFalse);
    expect(f.decks, hasLength(1));
    f.player.applyPolicy(f.player.listKey, TransitionPolicy.off);
    f.player.setGapless(true);
    await settle();
    expect(f.player.policy.preset, isNot(TransitionPreset.auto));
    expect(f.player.gapless, isTrue);
    f.player.applyPolicy(f.player.listKey, const TransitionPolicy(TransitionPreset.auto));
    await settle();
    expect(f.player.policy.preset, TransitionPreset.auto);
    expect(f.player.gapless, isTrue); // Gapless is independent of list fades.
  });
}
