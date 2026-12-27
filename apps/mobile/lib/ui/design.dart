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
ThemeData yamTheme(String name, {Brightness system = Brightness.light, bool solidGlass = false}) {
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
  // Small controls use the same tint and rim as the larger glass surface.
  // They do not each need a separate blur pass, particularly on older phones.
  final controlTint = solidGlass
      ? background
      : Colors.black.withValues(alpha: dark ? .24 : .10);
  final controlRim = solidGlass
      ? line
      : Colors.white.withValues(alpha: dark ? .48 : .88);
  final controlSide = glass ? BorderSide(color: controlRim) : null;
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
        backgroundColor: glass ? controlTint : null,
        foregroundColor: glass ? text : null,
        side: controlSide,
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
        backgroundColor: glass ? controlTint : null,
        side: controlSide,
        shape: glass ? const StadiumBorder() : null,
        minimumSize: const Size(44, 46),
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: glass ? IconButton.styleFrom(
        backgroundColor: controlTint,
        foregroundColor: text,
        side: controlSide,
        shape: const CircleBorder(),
      ) : null,
    ),
    chipTheme: glass ? ChipThemeData(
      backgroundColor: controlTint,
      selectedColor: controlTint,
      side: BorderSide(color: controlRim),
      shape: const StadiumBorder(),
      checkmarkColor: accent,
      labelStyle: TextStyle(color: text),
    ) : const ChipThemeData(),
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
      glassModes.containsKey(library.previewTheme ?? library.profile?.theme ?? 'glass');
  bool get glassEffects =>
      glassEnabled &&
      !MediaQuery.highContrastOf(this) &&
      !MediaQuery.disableAnimationsOf(this);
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
      Navigator.push(this, MaterialPageRoute<void>(builder: (_) => screen));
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
    _bytes = store.files?.coverBytes(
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
                  final pixels = (size * MediaQuery.devicePixelRatioOf(context))
                      .round()
                      .clamp(64, 1600);
                  return Image.memory(
                    bytes,
                    cacheWidth: pixels,
                    fit: BoxFit.cover,
                    filterQuality: FilterQuality.medium,
                    frameBuilder: (_, child, frame, synchronous) =>
                        synchronous || frame != null ? child : placeholder,
                    errorBuilder: (_, _, _) => Image.memory(
                      bytes,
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
class GlassBackdrop extends StatelessWidget {
  const GlassBackdrop({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (!context.glassEffects) return child;
    final player = context.library.player;
    final dark = context.colors.brightness == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: [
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
                    return Opacity(
                      opacity: dark ? .29 : .30,
                      child: ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: 24,
                          sigmaY: 24,
                        ),
                        child: FittedBox(
                          fit: BoxFit.cover,
                          child: song == null ? const Sleeve(0, size: 160) : Cover(song, size: 160),
                        ),
                      ),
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
  const GlassPanel({super.key, required this.child, this.radius = 24, this.control = false});
  final Widget child;
  final double radius;
  final bool control;
  @override
  Widget build(BuildContext context) {
    if (!context.glassEnabled) {
      return Material(color: context.colors.surface, child: child);
    }
    final dark = context.colors.brightness == Brightness.dark;
    final effects = context.glassEffects;
    final rim = Colors.white.withValues(alpha: dark ? .48 : .88);
    final corner = BorderRadius.circular(radius);
    final panel = ColoredBox(
      color: control && effects
          ? Colors.black.withValues(alpha: dark ? .24 : .10)
          : context.colors.surface.withValues(
              alpha: effects ? (dark ? .18 : .20) : 1,
            ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: effects
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white.withValues(alpha: dark ? .21 : .44),
                    Colors.transparent,
                    Colors.white.withValues(alpha: dark ? .08 : .16),
                  ],
                  stops: const [0, .34, 1],
                )
              : null,
          border: Border.all(
            color: effects ? rim : context.colors.outlineVariant,
          ),
          borderRadius: corner,
        ),
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
    return ClipRRect(
      borderRadius: corner,
      child: effects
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
            foregroundColor: context.colors.onSurface,
            disabledForegroundColor: context.muted,
            side: BorderSide.none,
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

/// Glass tint over the already composited navigation panel, without extra blur.
class GlassNavSurface extends StatelessWidget {
  const GlassNavSurface({super.key, required this.selected, required this.child});
  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!context.glassEnabled) return child;
    final effects = context.glassEffects;
    final dark = context.colors.brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: effects
              ? Colors.black.withValues(alpha: dark ? .24 : .10)
              : context.colors.surface,
          border: Border.all(
            color: selected ? context.colors.primary
                : effects ? Colors.white.withValues(alpha: dark ? .42 : .82)
                : context.colors.outlineVariant,
          ),
          gradient: effects ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Colors.white.withValues(alpha: dark ? .17 : .32), Colors.transparent],
          ) : null,
          boxShadow: effects ? [BoxShadow(
            color: Colors.black.withValues(alpha: .13),
            blurRadius: 5,
            offset: const Offset(0, 2),
          )] : null,
        ),
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
  }
}

class Heading extends StatelessWidget {
  const Heading(this.text, {super.key, this.action, this.onTap});
  final String text;
  final String? action;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(gutter, 24, 12, 10),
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
