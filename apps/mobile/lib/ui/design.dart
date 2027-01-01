import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../data/library.dart';
import '../data/models.dart';

const paper = Color(0xfff8f7f4),
    ink = Color(0xff141413),
    flame = Color(0xffed4925);
const gutter = 20.0;
const displayFamily = 'serif';

// Shared profile IDs and colors, with native translucent surfaces below.
const glassModes = {
  'glass': 'System',
  'glass-light': 'Light',
  'glass-dark': 'Dark',
};
ThemeData yamTheme(String name, {Brightness system = Brightness.light}) {
  final glass = glassModes.containsKey(name);
  final dark = glass
      ? name == 'glass-dark' || name == 'glass' && system == Brightness.dark
      : name != 'paper';
  final background = glass
      ? (dark ? const Color(0xff101318) : const Color(0xfff5f6f7))
      : (dark ? ink : paper);
  final text = glass
      ? (dark ? Colors.white : const Color(0xff12171d))
      : (dark ? paper : ink);
  final accent = glass
      ? (dark ? const Color(0xffffd3c4) : const Color(0xff70200e))
      : switch (name) {
          'lagoon' => const Color(0xff76d6b3),
          'ember' => const Color(0xffff8061),
          _ => const Color(0xffb83518),
        };
  final line = dark ? const Color(0xff3f3d37) : const Color(0xffdedbd2);
  final scheme = ColorScheme.fromSeed(
    seedColor: accent,
    brightness: dark ? Brightness.dark : Brightness.light,
    surface: background,
    onSurface: text,
    primary: accent,
    onPrimary: dark ? ink : Colors.white,
    onSurfaceVariant: glass
        ? (dark ? const Color(0xfff0f3f8) : const Color(0xff343c45))
        : dark
        ? const Color(0xffb7b3a9)
        : const Color(0xff656058),
    outlineVariant: line,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    dividerTheme: DividerThemeData(color: line, thickness: 1, space: 1),
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      foregroundColor: text,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    inputDecorationTheme: InputDecorationTheme(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      labelStyle: TextStyle(color: scheme.onSurfaceVariant),
      filled: glass,
      fillColor: glass ? background.withValues(alpha: .35) : null,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(glass ? 18 : 4)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(glass ? 18 : 4),
        borderSide: BorderSide(color: line),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 17),
        minimumSize: const Size(0, 46),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(glass ? 28 : 4),
        ),
        textStyle: const TextStyle(
          fontFamily: 'Roboto',
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: text,
        minimumSize: const Size(44, 46),
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: text,
      contentTextStyle: TextStyle(color: background),
    ),
    splashFactory: NoSplash.splashFactory,
  );
}

class Store extends InheritedNotifier<Library> {
  const Store({super.key, required Library library, required super.child})
    : super(notifier: library);
  static Library of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Store>()!.notifier!;
}

extension YamContext on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  Library get library => Store.of(this);
  Color get muted => colors.onSurfaceVariant;
  bool get glassEnabled =>
      glassModes.containsKey(library.appearance);
  bool get glassEffects =>
      glassEnabled &&
      !MediaQuery.highContrastOf(this) &&
      !MediaQuery.disableAnimationsOf(this);
  bool get liveGlassBlur => glassEffects && Theme.of(this).platform != TargetPlatform.android;
  bool get lightGlass => glassEnabled && colors.brightness == Brightness.light;
  Color get glassControlForeground => lightGlass ? Colors.white : colors.onSurface;
  Color get glassControlFill => lightGlass
      ? (glassEffects ? const Color(0xd9232b35) : const Color(0xff232b35))
      : glassEffects ? Colors.black.withValues(alpha: .24) : colors.surface;
  TextStyle display(double size) => TextStyle(
    fontFamily: glassEnabled
        ? 'Roboto'
        : Platform.isIOS
        ? 'Georgia'
        : displayFamily,
    fontSize: size,
    letterSpacing: -size * .03,
    height: 1.13,
    color: colors.onSurface,
    fontWeight: glassEnabled ? FontWeight.w700 : FontWeight.w400,
  );
  TextStyle get note => TextStyle(color: muted, fontSize: 14, height: 1.45);
  TextStyle get label => TextStyle(
    color: colors.primary,
    fontSize: 11,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.45,
  );
  Future<void> open(Widget screen) =>
      Navigator.push(this, MaterialPageRoute<void>(
        allowSnapshotting: false, builder: (_) => screen,
      ));
}

class Mark extends StatelessWidget {
  const Mark({super.key, this.size = 32});
  final double size;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      CustomPaint(size: Size.square(size), painter: const _MarkPainter()),
      SizedBox(width: size * .24),
      Text(
        'Yam',
        style: TextStyle(
          fontWeight: FontWeight.w900,
          letterSpacing: -size * .061,
          fontSize: size * .92,
          height: 1.1,
        ),
      ),
    ],
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 64, 64),
        const Radius.circular(14),
      ),
      Paint()..color = flame,
    );
    canvas.translate(32, 32);
    canvas.rotate(.4);
    canvas.translate(-32, -32);
    for (final (x, w, h) in [
      (17.0, 12.0, 34.0),
      (32.0, 14.0, 52.0),
      (48.0, 12.0, 34.0),
    ]) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, 32), width: w, height: h),
        Paint()..color = ink,
      );
    }
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) => false;
}

/// Vector record sleeves keep artwork local even for untagged albums.
class Sleeve extends StatelessWidget {
  const Sleeve(this.seed, {super.key, this.size});
  final int seed;
  final double? size;
  @override
  Widget build(BuildContext context) => ClipRect(
    child: CustomPaint(
      size: size == null ? Size.infinite : Size.square(size!),
      painter: _SleevePainter(seed),
    ),
  );
}

class _SleevePainter extends CustomPainter {
  const _SleevePainter(this.seed);
  final int seed;
  @override
  void paint(Canvas canvas, Size size) {
    final s = math.max(size.width, size.height);
    canvas.clipRect(Offset.zero & size);
    canvas.translate((size.width - s) / 2, (size.height - s) / 2);
    canvas.scale(s / 200);
    final dark = seed.isOdd;
    final label = dark ? paper : flame;
    final base = dark ? ink : paper;
    final line = dark ? flame : ink;
    final paint = Paint()
      ..isAntiAlias = true
      ..color = base;
    canvas.drawRect(const Rect.fromLTWH(0, 0, 200, 200), paint);
    switch (seed % 4) {
      case 0:
      case 1:
        final center = seed % 4 == 0
            ? const Offset(145, 76)
            : const Offset(62, 115);
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 200, 200),
          paint..color = flame,
        );
        canvas.drawCircle(center, 124, paint..color = ink);
        for (int i = 1; i <= 21; i++) {
          paint
            ..style = PaintingStyle.stroke
            ..strokeWidth = i % 4 == 0 ? 0.9 : 0.45
            ..color = paper.withValues(alpha: i % 4 == 0 ? 0.9 : 0.45);
          canvas.drawCircle(center, 38 + i * 3.7, paint);
        }
        paint
          ..style = PaintingStyle.fill
          ..color = label;
        canvas.drawCircle(center, 37, paint);
        canvas.drawCircle(center, 3, paint..color = ink);
        canvas.drawPath(
          Path()
            ..moveTo(0, 0)
            ..lineTo(98, 0)
            ..lineTo(2, 200)
            ..lineTo(0, 200)
            ..close(),
          paint..color = paper,
        );
        for (int i = 0; i < 8; i++) {
          canvas.drawLine(
            Offset(12 + i * 11, 0),
            Offset(-84 + i * 11, 200),
            paint
              ..color = ink
              ..strokeWidth = 1 + i * .7,
          );
        }
      case 2:
        canvas.translate(100, 100);
        canvas.rotate(.32);
        for (int i = -5; i < 6; i++) {
          canvas.drawOval(
            Rect.fromCenter(center: Offset(i * 23, 0), width: 54, height: 280),
            paint
              ..color = i < 2 ? line : flame
              ..style = PaintingStyle.fill,
          );
          canvas.drawOval(
            Rect.fromCenter(center: Offset(i * 23, 0), width: 54, height: 280),
            paint
              ..color = paper
              ..strokeWidth = 2
              ..style = PaintingStyle.stroke,
          );
        }
      default:
        for (int i = 0; i < 23; i++) {
          canvas.drawCircle(
            const Offset(100, 100),
            156 - i * 6,
            paint
              ..style = PaintingStyle.stroke
              ..color = line
              ..strokeWidth = 2.8,
          );
        }
        canvas.drawCircle(
          const Offset(100, 100),
          32,
          paint
            ..color = label
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(const Offset(100, 100), 4, paint..color = base);
    }
  }

  @override
  bool shouldRepaint(_SleevePainter oldDelegate) => seed != oldDelegate.seed;
}

String artistInitials(String name) {
  final words = RegExp(r'[\p{L}\p{N}]+', unicode: true).allMatches(name).take(2);
  final initials = words.map((word) => String.fromCharCode(word.group(0)!.runes.first).toUpperCase()).join();
  return initials.isEmpty ? '?' : initials;
}

/// Optional local server portrait; initials remain visible if unavailable.
class ArtistAvatar extends StatefulWidget {
  const ArtistAvatar(this.name, {required this.size, super.key});
  final String name;
  final double size;
  @override
  State<ArtistAvatar> createState() => _ArtistAvatarState();
}

class _ArtistAvatarState extends State<ArtistAvatar> {
  Future<Uint8List?>? _bytes;
  Object? _identity;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(ArtistAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _resolve();
  }

  void _resolve() {
    final store = context.library;
    final art = store.catalogue.artistPortraits[widget.name];
    final identity = (art, store.files, store.offline, store.api);
    if (_identity == identity) return;
    _identity = identity;
    _bytes = art == null ? null : store.files?.coverBytes(
      store.offline ? null : store.api, art,
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.name, size = widget.size;
    var hash = 0;
    for (final rune in name.runes) { hash = (hash * 31 + rune) & 0xffffffff; }
    final tint = HSLColor.fromAHSL(1, (hash % 360).toDouble(), .32, .5).toColor();
    final fill = Color.lerp(context.colors.surface, tint, .24)!;
    final placeholder = DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: fill,
      border: Border.all(color: context.colors.outlineVariant)),
      child: Center(child: Padding(padding: EdgeInsets.all(size * .14), child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(artistInitials(name), style: TextStyle(color: context.colors.onSurface,
          fontSize: size * .30, fontWeight: FontWeight.w600, letterSpacing: -size * .012)),
      ))),
    );
    return ExcludeSemantics(child: SizedBox.square(dimension: size,
      child: _bytes == null ? placeholder : FutureBuilder<Uint8List?>(
        key: ValueKey(_identity),
        future: _bytes,
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          if (snapshot.connectionState != ConnectionState.done || bytes == null) return placeholder;
          return ClipOval(child: Image.memory(bytes, fit: BoxFit.cover,
            cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(64, 768).toInt(),
            frameBuilder: (_, child, frame, synchronous) => synchronous || frame != null ? child : placeholder,
            errorBuilder: (_, _, _) => placeholder,
          ));
        },
      ),
    ));
  }
}

class Cover extends StatefulWidget {
  const Cover(this.song, {super.key, this.size = 52});
  final Song song;
  final double size;
  @override
  State<Cover> createState() => _CoverState();
}

class _CoverState extends State<Cover> {
  Future<Uint8List?>? _bytes;
  Object? _identity;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(Cover oldWidget) {
    super.didUpdateWidget(oldWidget);
    _resolve();
  }

  void _resolve() {
    final store = context.library;
    final identity = (widget.song.art, store.files, store.offline, store.api);
    if (_identity == identity) return;
    _identity = identity;
    _bytes = widget.song.art == null ? null : store.files?.coverBytes(
      store.offline ? null : store.api,
      widget.song.art,
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final placeholder = Sleeve(
      (widget.song.albumDisplayArtist + widget.song.albumTitle).codeUnits.fold(
        0,
        (a, b) => a * 31 + b,
      ),
      size: size,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(context.glassEnabled ? 8 : 3),
      child: SizedBox.square(
        dimension: size,
        child: _bytes == null
            ? placeholder
            : FutureBuilder<Uint8List?>(
                key: ValueKey(_identity),
                future: _bytes,
                builder: (context, snapshot) {
                  final bytes = snapshot.data;
                  if (snapshot.connectionState != ConnectionState.done ||
                      bytes == null) {
                    return placeholder;
                  }
                  // Some Android decoders fail when both resize dimensions are
                  // passed. Use memory-backed bytes, one dimension, then retry with
                  // the original image, instead of silently abandoning valid covers.
                  // Quantize similar row sizes to a common decoder key.
                  final physical = size * MediaQuery.devicePixelRatioOf(context);
                  final pixels = size <= 64
                      ? ((physical / 64).ceil() * 64).clamp(64, 256)
                      : physical.round().clamp(64, 1600);
                  return Image.memory(
                    bytes,
                    cacheWidth: pixels,
                    fit: BoxFit.cover,
                    filterQuality: FilterQuality.medium,
                    frameBuilder: (_, child, frame, synchronous) =>
                        synchronous || frame != null ? child : placeholder,
                    errorBuilder: (_, _, _) => Image.memory(
                      bytes,
                      cacheHeight: pixels,
                      fit: BoxFit.cover,
                      frameBuilder: (_, child, frame, synchronous) =>
                          synchronous || frame != null ? child : placeholder,
                      errorBuilder: (_, error, _) {
                        debugPrint(
                          'Yam: cover decoding failed (${error.runtimeType})',
                        );
                        return placeholder;
                      },
                    ),
                  );
                },
              ),
      ),
    );
  }
}

/// One static, dimmed artwork layer per screen. Lists aren't individually blurred.
// The cached artwork backdrop also keeps the Android and iPhone palette
// consistent without full-screen GPU readbacks.
// Cache six tiny prepared background rasters per profile's file store.
final _softCoverCache = Expando<Map<Object, Future<Uint8List?>>>('glass backdrop');

Future<Uint8List?> _renderSoftCover(Future<Uint8List?>? source, int seed) async {
  ui.Image? decoded, blurred;
  ui.Picture? picture;
  const bounds = Rect.fromLTWH(0, 0, 64, 64);
  try {
    try {
      final bytes = await source;
      if (bytes != null) {
        final codec = await ui.instantiateImageCodec(bytes, targetWidth: 64,
            targetHeight: 64, allowUpscaling: false);
        try {
          decoded = (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      }
    } catch (_) {}
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.saveLayer(bounds, Paint()..imageFilter = ui.ImageFilter.blur(
        sigmaX: 5, sigmaY: 5, tileMode: TileMode.clamp));
    final art = decoded;
    if (art != null) {
      canvas.drawImageRect(art, Rect.fromLTWH(0, 0,
          art.width.toDouble(), art.height.toDouble()), bounds,
          Paint()..filterQuality = FilterQuality.low);
    } else {
      _SleevePainter(seed).paint(canvas, bounds.size);
    }
    canvas.restore();
    picture = recorder.endRecording();
    blurred = await picture.toImage(64, 64);
    return (await blurred.toByteData(format: ui.ImageByteFormat.png))?.buffer.asUint8List();
  } catch (_) {
    return null;
  } finally {
    decoded?.dispose();
    blurred?.dispose();
    picture?.dispose();
  }
}

class SoftArtworkBackdrop extends StatefulWidget {
  const SoftArtworkBackdrop(this.song, {super.key});
  final Song? song;
  @override
  State<SoftArtworkBackdrop> createState() => _SoftArtworkBackdropState();
}

class _SoftArtworkBackdropState extends State<SoftArtworkBackdrop> {
  Object? _identity, _profileFiles;
  Uint8List? _visible;
  int _revision = 0;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }
  @override
  void didUpdateWidget(SoftArtworkBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    _resolve();
  }
  void _resolve() {
    final library = context.library, song = widget.song;
    final files = library.files, art = song?.art;
    final seed = song == null ? 0 : (song.albumDisplayArtist + song.albumTitle)
        .codeUnits.fold(0, (a, b) => a * 31 + b);
    final key = art ?? seed, identity = (files, key, library.offline, library.api);
    if (_identity == identity) return;
    if (!identical(_profileFiles, files)) {
      _profileFiles = files;
      _visible = null;
    }
    _identity = identity;
    final revision = ++_revision;
    Future<Uint8List?> render() => _renderSoftCover(
        art == null || files == null ? null :
            files.coverBytes(library.offline ? null : library.api, art), seed);
    final cache = files == null ? null :
        (_softCoverCache[files] ??= <Object, Future<Uint8List?>>{});
    final pending = cache == null ? render() :
        (cache.remove(key) ?? render());
    if (cache != null) {
      cache[key] = pending;
      while (cache.length > 6) {
        cache.remove(cache.keys.first);
      }
    }
    unawaited(pending.then((bytes) {
      if (bytes == null && cache?[key] == pending) cache?.remove(key);
      if (mounted && revision == _revision && bytes != null) {
        setState(() => _visible = bytes);
      }
    }));
  }
  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero :
        const Duration(milliseconds: 300),
    layoutBuilder: (current, previous) => Stack(fit: StackFit.expand,
        children: [...previous, ?current]),
    child: _visible == null
        ? const SizedBox.expand(key: ValueKey('empty-soft-backdrop'))
        : Image.memory(_visible!, key: ObjectKey(_visible), fit: BoxFit.cover,
            filterQuality: FilterQuality.medium, gaplessPlayback: true),
  );
  @override
  void dispose() {
    _revision++;
    super.dispose();
  }
}

class GlassBackdrop extends StatelessWidget {
  const GlassBackdrop({super.key, required this.child, this.browserMobile = false});
  final Widget child;
  final bool browserMobile;
  @override
  Widget build(BuildContext context) {
    if (!context.glassEffects) {
      return context.glassEnabled
          ? Material(color: context.colors.surface, child: child) : child;
    }
    final player = context.library.player;
    final dark = context.colors.brightness == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: ColoredBox(color: context.colors.surface)),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [context.colors.primary.withValues(alpha: dark ? .12 : .08), Colors.transparent, context.colors.primary.withValues(alpha: dark ? .09 : .06)],
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: RepaintBoundary(
                child: ListenableBuilder(
                  listenable: player,
                  builder: (context, _) {
                    final songs = context.library.catalogue.songs.values;
                    final song = player.current ?? (songs.isEmpty ? null : songs.first);
                    final artwork = SoftArtworkBackdrop(song);
                    return Opacity(
                      opacity: browserMobile ? (dark ? .82 : .30) : (dark ? .29 : .30),
                      child: browserMobile && dark
                          ? ColorFiltered(
                              colorFilter: ColorFilter.mode(
                                Colors.black.withValues(alpha: .52), BlendMode.srcATop),
                              child: artwork,
                            )
                          : artwork,
                    );
                  },
                ),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// Limited compositing: curved rim, gentle specular highlight and real backdrop blur.
class GlassPanel extends StatelessWidget {
  const GlassPanel({super.key, required this.child, this.radius = 24, this.control = false, this.blur = true, this.anchored = false, this.overContent = false});
  final Widget child;
  final double radius;
  final bool control;
  // Large content regions can reuse the pre-softened artwork behind them.
  final bool blur;
  // Edge-to-edge transport strip: one subtle upper highlight, no box rim.
  final bool anchored;
  // A glass surface over REAL scrolling content needs a stronger contrast
  // tint than one over the already dim artwork backdrop. Keep it translucent.
  final bool overContent;
  @override
  Widget build(BuildContext context) {
    if (!context.glassEnabled) {
      return Material(color: context.colors.surface, child: child);
    }
    final dark = context.colors.brightness == Brightness.dark;
    final effects = context.glassEffects;
    final tintedControl = control && context.lightGlass;
    final rim = Colors.white.withValues(alpha: overContent && effects
        ? (dark ? .34 : .48) : tintedControl ? .55 : dark ? .48 : .88);
    final tint = overContent && effects
        ? anchored
            ? (dark ? context.colors.surface.withValues(alpha: .58) : context.colors.surface.withValues(alpha: .73))
            : (dark ? context.colors.surface.withValues(alpha: .65) : context.glassControlFill)
        : control ? context.glassControlFill : context.colors.surface.withValues(
            alpha: effects ? (anchored ? (dark ? .14 : .22) : (dark ? .18 : .20)) : 1,
          );
    final corner = BorderRadius.circular(radius);
    final panel = ColoredBox(
      color: tint,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: effects
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white.withValues(alpha: overContent ? (dark ? .04 : .10) : anchored ? (dark ? .10 : .20) : tintedControl ? .16 : dark ? .21 : .44),
                    Colors.transparent,
                    Colors.white.withValues(alpha: overContent ? (dark ? .02 : .04) : anchored ? (dark ? .04 : .08) : tintedControl ? .06 : dark ? .08 : .16),
                  ],
                  stops: const [0, .34, 1],
                )
              : null,
          border: anchored ? Border(top: BorderSide(
            color: effects ? rim.withValues(alpha: .18) : context.colors.outlineVariant,
          )) : Border.all(color: effects ? rim : context.colors.outlineVariant),
          borderRadius: corner,
        ),
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
    return ClipRRect(
      borderRadius: corner,
      child: blur && context.liveGlassBlur && !overContent
          ? BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8),
              child: panel,
            )
          : panel,
    );
  }
}

/// Shared primary action: an actual translucent, softly raised glass surface.
class GlassAction extends StatelessWidget {
  const GlassAction({
    super.key,
    required this.onPressed,
    required this.child,
  }) : icon = null;
  const GlassAction.icon({
    super.key,
    required this.onPressed,
    required Widget label,
    required Widget this.icon,
  }) : child = label;

  final VoidCallback? onPressed;
  final Widget child;
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final glass = context.glassEnabled;
    final effects = context.glassEffects;
    final style = glass
        ? FilledButton.styleFrom(
            backgroundColor: Colors.transparent,
            disabledBackgroundColor: Colors.transparent,
            foregroundColor: context.glassControlForeground,
            disabledForegroundColor: context.glassControlForeground.withValues(alpha: .5),
          )
        : null;
    final button = icon == null
        ? FilledButton(onPressed: onPressed, style: style, child: child)
        : FilledButton.icon(
            onPressed: onPressed, style: style, icon: icon!, label: child,
          );
    if (!glass) return button;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        boxShadow: effects
            ? [BoxShadow(
                color: Colors.black.withValues(alpha: .18),
                blurRadius: 9,
                offset: const Offset(0, 3),
              )]
            : null,
      ),
      child: GlassPanel(radius: 28, control: true, child: button),
    );
  }
}

class Heading extends StatelessWidget {
  const Heading(this.text, {super.key, this.action, this.onTap, this.topSpacing = 24});
  final String text;
  final String? action;
  final VoidCallback? onTap;
  final double topSpacing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(gutter, topSpacing, 12, 10),
    child: Row(
      children: [
        Expanded(child: Text(text, style: context.display(29))),
        if (action != null)
          TextButton(
            onPressed: onTap,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(action!),
                const SizedBox(width: 5),
                const Icon(Icons.arrow_forward, size: 17),
              ],
            ),
          ),
      ],
    ),
  );
}

class Notice extends StatelessWidget {
  const Notice(
    this.title,
    this.text, {
    super.key,
    this.icon = Icons.album_outlined,
    this.action,
  });
  final String title, text;
  final IconData icon;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 36),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 36, color: context.colors.primary),
        const SizedBox(height: 18),
        Text(title, style: context.display(30)),
        const SizedBox(height: 8),
        Text(text, style: context.note),
        if (action != null)
          Padding(padding: const EdgeInsets.only(top: 14), child: action),
      ],
    ),
  );
}
