part of 'output.dart';

// Deliberate build-only opt-in until the S9's native clipping seam is checked.
const _experimentalPcm = bool.fromEnvironment('YAM_PCM_TRANSITIONS');
// A second independent build-only gate: section splices use the existing
// Android renderer, but require physical seam/decoder validation before release.
const _experimentalDjSections = bool.fromEnvironment('YAM_DJ_SECTION_TRANSITIONS');
const _experimentalIosDjSections = bool.fromEnvironment('YAM_IOS_DJ_SECTION_TRANSITIONS');
bool get _iosSectionBuild => Platform.isIOS && _experimentalPcm &&
    _experimentalDjSections && _experimentalIosDjSections;

class DjSection {
  const DjSection(this.from,this.to,this.start,this.end,this.sourceVersion,
      this.targetVersion,this.sourceETag,this.targetETag);
  final int from,to;
  final Duration start,end;
  final String sourceVersion,targetVersion,sourceETag,targetETag;
  Duration get overlap => end-start;
  bool validFor(Duration duration) => start >= const Duration(seconds: 45) &&
      end < duration-const Duration(seconds: 12) &&
      overlap >= const Duration(milliseconds: 1400) &&
      overlap <= const Duration(seconds: 4) &&
      RegExp(r'^[0-9a-f]{64}$').hasMatch(sourceVersion) &&
      RegExp(r'^[0-9a-f]{64}$').hasMatch(targetVersion) &&
      RegExp(r'^"[0-9a-f]+-[0-9a-f]+"$').hasMatch(sourceETag) &&
      RegExp(r'^"[0-9a-f]+-[0-9a-f]+"$').hasMatch(targetETag);
}

abstract interface class DjSectionSpliceDeck implements PcmSpliceDeck {
  Future<bool> prepareDjSectionSplice(AudioSource outgoing, Duration outgoingDuration,
      AudioSource incoming, DjSection section);
}


/// Capability for a finite, pre-rendered mix followed by the real successor
/// on the same player. The temporary clip maps to the outgoing logical song;
/// the clipped tail maps to the incoming song with its original time origin.
abstract interface class PcmSpliceDeck implements FadeDeck {
  bool get supportsPcmSplice;
  bool get isPcmMix;
  Duration? get pcmMixStart;
  Future<bool> preparePcmSplice(AudioSource outgoing, Duration outgoingDuration,
      AudioSource incoming, Duration overlap, {bool trimQuietOutro = false});
  Future<void> seekPcmOffset(Duration offset);
  void cancelPcmPreparation();
}

class _PcmSplice {
  _PcmSplice(this.outgoing, this.outgoingDuration, this.incoming,
      this.incomingDuration, this.overlap, this.mixStart, this.file, this.stagedIncoming)
      : mixed = AudioSource.file(file.path),
        continuation = ClippingAudioSource(
          child: AudioSource.uri(stagedIncoming.source.uri),
          start: overlap,
        );
  final AudioSource outgoing, incoming;
  final Duration outgoingDuration, incomingDuration, overlap, mixStart;
  final File file;
  final AudioSource mixed;
  final ClippingAudioSource continuation;
  final PcmStagedSource stagedIncoming;
  bool _released = false, _mixedReleased = false;

  AudioSource? logical(AudioSource? raw) => raw == mixed ? outgoing
      : raw == continuation ? incoming : raw;
  Duration offset(AudioSource? raw) => raw == mixed ? mixStart
      : raw == continuation ? overlap : Duration.zero;
  Duration? duration(AudioSource? raw, Duration? native) => raw == mixed ? outgoingDuration
      : raw == continuation ? incomingDuration : native;
  Future<void> releaseMixed() async {
    if (_mixedReleased) return;
    _mixedReleased = true;
    try { await file.delete(); } on FileSystemException { /* Native cache reaps stale clips. */ }
  }
  Future<void> release() async {
    if (_released) return;
    _released = true;
    await releaseMixed();
    await stagedIncoming.release();
  }
}

bool _finiteFile(AudioSource? source) => source is UriAudioSource && source.uri.scheme == 'file';

bool _pcmSource(AudioSource? source) => _finiteFile(source) ||
    source is YamSource && !source.convert && !source.eq && source.offset == Duration.zero;

/// The temporary original remains available until its clipped native
/// continuation is removed. Existing downloaded files are borrowed, not owned.
class PcmStagedSource {
  PcmStagedSource._(this.source, this._folder, this._original, this._length, this._etag, [this._version]);
  final UriAudioSource source;
  final Directory? _folder;
  final YamSource? _original;
  final int? _length;
  final String? _etag, _version;
  bool matchesDjStamp(String version, String etag) =>
      _version == version && _etag == etag && _original?.matchesDjStamp(version,etag) == true;
  bool get matchesCurrent => _original == null ||
      (_original._sourceLength == null || _original._sourceLength == _length) &&
      (_original._etag == null || _original._etag == _etag);
  Future<void> release() async {
    try { await _folder?.delete(recursive: true); } on FileSystemException { /* OS cache. */ }
  }
}

/// One background original-file staging budget per join. Only an authenticated,
/// validated full byte range is accepted. An optional staging failure never
/// reports a transport error for the active native stream or delays initial play.
class PcmSourceStager {
  PcmSourceStager({this.cache, int maxBytes = 24 * 1024 * 1024,
      Duration timeout = const Duration(seconds: 8)})
      : _remaining = maxBytes {
    _deadline = Timer(timeout, cancel);
  }
  final Directory? cache;
  int _remaining;
  final _cancellation = MediaCancellation();
  late final Timer _deadline;
  void cancel() => _cancellation.cancel('PCM staging changed or timed out.');
  void finish() => _deadline.cancel();

  Future<PcmStagedSource> stage(AudioSource logical) async {
    _cancellation.check();
    if (_finiteFile(logical)) return PcmStagedSource._(logical as UriAudioSource, null, null, null, null);
    if (logical is! YamSource || !_pcmSource(logical)) throw const Failure('Unsupported PCM source.');
    // Reuse the exact existing validation and authenticated client, but isolate
    // optional staging diagnostics from the active player's recovery callback.
    final checked = YamSource(logical.client, logical.id, convert: false, eq: false,
        offset: Duration.zero)
      .._sourceLength = logical._sourceLength
      .._etag = logical._etag
      .._sourceVersion = logical._sourceVersion;
    if (checked._sourceLength != null && checked._sourceLength! > _remaining) {
      throw const Failure('PCM staging exceeds the byte budget.');
    }
    Directory? folder;
    RandomAccessFile? sink;
    StreamIterator<List<int>>? reader;
    bool complete = false;
    try {
      final pending = checked._requestRange(0, null, cancellation: _cancellation,
          requireValidator: true).then((response) async {
        if (_cancellation.cancelled) {
          await response.stream.listen((_) {}).cancel();
          _cancellation.check();
        }
        return response;
      });
      final response = await _cancellation.race(pending);
      final iterator = reader = StreamIterator(response.stream);
      _cancellation.onCancel(() => unawaited(iterator.cancel().catchError((Object _) {})));
      final length = response.contentLength;
      if (length == null || length <= 0 || length != response.sourceLength ||
          response.offset != 0 || length > _remaining) {
        throw const Failure('PCM staging requires a bounded complete original.');
      }
      _cancellation.check();
      final base = cache ?? await getApplicationCacheDirectory();
      final root = Directory('${base.path}/yam-transition-originals');
      await root.create(recursive: true);
      folder = await root.createTemp('run-');
      final suffix = switch (response.contentType) {
        'audio/mpeg' => 'mp3',
        'audio/mp4' => 'm4a',
        'audio/flac' => 'flac',
        'audio/wav' => 'wav',
        'audio/ogg' => 'ogg',
        _ => 'audio',
      };
      final file = File('${folder.path}/original.$suffix');
      sink = await file.open(mode: FileMode.writeOnly);
      var count = 0;
      while (await _cancellation.race(iterator.moveNext())) {
        _cancellation.check();
        final bytes = iterator.current;
        count += bytes.length;
        _remaining -= bytes.length;
        if (count > length || _remaining < 0) throw const Failure('PCM staging exceeded its byte budget.');
        await sink.writeFrom(bytes);
      }
      _cancellation.check();
      if (count != length) throw const Failure('Incomplete PCM original.');
      await sink.close();
      sink = null;
      final staged = PcmStagedSource._(AudioSource.file(file.path), folder, logical,
          checked._sourceLength, checked._etag,
          checked._sourceVersionConflict ? null : checked._sourceVersion);
      if (!staged.matchesCurrent) throw const Failure('Original changed during PCM staging.');
      complete = true;
      return staged;
    } finally {
      await reader?.cancel();
      await sink?.close();
      _cancellation.onCancel(null);
      if (!complete) {
        try { await folder?.delete(recursive: true); } on FileSystemException { /* OS cache. */ }
      }
    }
  }
}

/// The platform renderer produces a private clip. Cancelling the
/// owner invalidates the response immediately, while worker cleanup finishes
/// independently of playback. No server session or network is involved.
class _PcmRender {
  static const channel = MethodChannel('dev.noelka.yam/pcm-transition');
  static int _nextId = 0;
  final String id = 'pcm-${++_nextId}';
  bool cancelled = false;
  void cancel() {
    if (cancelled) return;
    cancelled = true;
    unawaited(channel.invokeMethod<void>('cancel', {'id': id}).catchError((Object _) {}));
  }

  Future<(File, Duration)?> render(UriAudioSource outgoing, Duration start,
      UriAudioSource incoming, Duration overlap, {bool trimQuietOutro = false,
      bool exactSilenceOnly = false}) async {
    try {
      final result = await channel.invokeMethod<Map>('render', {
        'id': id,
        'outgoing': outgoing.uri.toFilePath(),
        'incoming': incoming.uri.toFilePath(),
        'startMs': start.inMilliseconds,
        'overlapMs': overlap.inMilliseconds,
        'trimQuietOutro': trimQuietOutro,
        'exactSilenceOnly': exactSilenceOnly,
      });
      final path = result?['path'], actual = result?['startMs'];
      if (path is! String) return null;
      final file = File(path);
      if (actual is! int || actual < 0 || actual > start.inMilliseconds ||
          start.inMilliseconds - actual > 9500 || (!trimQuietOutro && actual != start.inMilliseconds)) {
        try { await file.delete(); } on FileSystemException { /* OS cache. */ }
        return null;
      }
      if (cancelled) {
        try { await file.delete(); } on FileSystemException { /* Already removed. */ }
        return null;
      }
      return (file, Duration(milliseconds: actual));
    } catch (_) { return null; }
  }
}
