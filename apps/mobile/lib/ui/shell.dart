import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/library.dart';
import '../data/transitions.dart';
import '../playback/player.dart';
import '../playback/queue.dart';
import '../playback/smart_transition.dart';
import 'design.dart';

part 'browse.dart';
part 'artist_page.dart';
part 'tracks.dart';
part 'playing.dart';
part 'transition_editor.dart';
part 'settings.dart';
part 'replay.dart';

// Actual app screens, exposed to the separate debug-only simulator entry point.
Widget yamSimulatorScreen(String page) => switch (page) {
  'playing' => const _NowPlaying(),
  'settings' => const _Settings(),
  _ => const Shell(),
};

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int tab = 0;
  void selectTab(int index) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => tab = index);
    final library = context.library;
    if (index == 1 || index == 0 && !library.offline) {
      unawaited(library.guard(() => library.refresh(all: false)));
    }
  }

  static const destinations = [
    (Icons.home_outlined, Icons.home_rounded, 'Home'),
    (Icons.album_outlined, Icons.album, 'Mixes'),
    (Icons.search, Icons.search, 'Search'),
    (Icons.library_music_outlined, Icons.library_music, 'Library'),
  ];
  @override
  Widget build(BuildContext context) {
    final library = context.library;
    final iphone = Theme.of(context).platform == TargetPlatform.iOS;
    final physicalInsets = MediaQuery.viewPaddingOf(context);
    // Same navigation and content hierarchy everywhere. Only compensate for
    // the extra real iPhone chrome when both sides consume display height.
    final compactHome = iphone && physicalInsets.top + physicalInsets.bottom >= 72;
    if (!library.connected) return const SizedBox.shrink();
    return PopScope(
      canPop: tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && tab != 0) selectTab(0);
      },
      child: Scaffold(
        extendBody: context.glassEnabled,
        body: GlassBackdrop(
          child: SafeArea(
            bottom: false,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 930),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(gutter, 10, 8, 10),
                      child: Row(
                        children: [
                          const Mark(key: ValueKey('header-mark')),
                          const Spacer(),
                          if (library.offline)
                            TextButton.icon(
                              icon: const Icon(
                                Icons.cloud_off_outlined,
                                size: 17,
                              ),
                              label: const Text('Reconnect'),
                              onPressed: library.refreshing
                                  ? null
                                  : () => library.guard(library.refresh),
                            ),
                          if (library.downloads.isNotEmpty)
                            IconButton(
                              tooltip: 'Downloads',
                              onPressed: () => context.open(const _Downloads()),
                              icon: const Icon(Icons.downloading_outlined),
                            ),
                          IconButton(
                            tooltip: 'Settings',
                            onPressed: () => context.open(const _Settings()),
                            icon: CircleAvatar(
                              radius: 18,
                              backgroundColor: context.colors.primary,
                              foregroundColor: context.colors.onPrimary,
                              child: Text(
                                library.user.name.characters.first
                                    .toUpperCase(),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (library.remotePresence != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 4),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            library.remotePresence!,
                            key: const ValueKey('remote-presence'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: context.colors.onSurfaceVariant),
                          ),
                        ),
                      ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: gutter),
                      child: Divider(),
                    ),
                    Expanded(
                      child: Builder(
                        builder: (context) => Padding(
                          padding: EdgeInsets.only(
                            bottom: context.glassEnabled
                                ? MediaQuery.paddingOf(context).bottom
                                : 0,
                          ),
                          child: RefreshIndicator(
                            color: context.colors.primary,
                            onRefresh: () => library.guard(library.refresh),
                            child: KeyedSubtree(
                              key: ValueKey(tab),
                              child: switch (tab) {
                                1 => const _Mixes(),
                                2 => const _Search(),
                                3 => const _LibraryPage(),
                                _ => _Home(compactPhone: compactHome),
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _FloatingMiniPlayer(safe: false),
            Material(
              key: const ValueKey('docked-navigation'),
              color: Colors.transparent,
              child: GlassPanel(radius: 0, control: true, edgeToEdge: iphone, child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Divider(),
                    Row(
                      children: [
                        for (final (index, item) in destinations.indexed)
                          Expanded(
                            child: Semantics(
                              key: ValueKey('nav-$index'),
                              selected: tab == index,
                              button: true,
                              label: item.$3,
                              onTap: () => selectTab(index),
                              child: ExcludeSemantics(
                                child: InkWell(
                                  onTap: () => selectTab(index),
                                  child: Padding(
                                    padding: EdgeInsets.symmetric(
                                      vertical: 10,
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          tab == index ? item.$2 : item.$1,
                                          size: 24,
                                          color: context.lightGlass ? (tab == index ? Colors.white : Colors.white70) : tab == index
                                              ? context.colors.primary
                                              : context.muted,
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          item.$3,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: context.lightGlass ? (tab == index ? Colors.white : Colors.white70) : tab == index
                                                ? context.colors.primary
                                                : context.muted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              )),
            ),
          ],
        ),
      ),
    );
  }
}

class _Screen extends StatelessWidget {
  const _Screen(
    this.title,
    this.child, {
    this.actions = const [],
    this.player = true,
  });
  final String title;
  final Widget child;
  final List<Widget> actions;
  final bool player;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      actions: actions,
      titleSpacing: 0,
      centerTitle: false,
      title: Text(
        title,
        maxLines: 1,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
    ),
    body: GlassBackdrop(
      child: SafeArea(
        top: false,
        bottom: !player,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 930),
            child: child,
          ),
        ),
      ),
    ),
    bottomNavigationBar: player ? const _FloatingMiniPlayer() : null,
  );
}

Future<bool> _confirm(
  BuildContext context,
  String title,
  String description,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.colors.surface,
        title: Text(title, style: context.display(27)),
        content: Text(description),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              action,
              style: TextStyle(color: context.colors.primary),
            ),
          ),
        ],
      ),
    ) ??
    false;

Widget _line(
  BuildContext context,
  IconData icon,
  String name,
  VoidCallback action, {
  int? count,
  String? subtitle,
}) => ListTile(
  contentPadding: const EdgeInsets.only(left: gutter, right: 14),
  leading: Icon(icon, color: context.colors.onSurface),
  title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
  subtitle: subtitle == null ? null : Text(subtitle, style: context.note),
  trailing: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (count != null) Text('$count', style: context.note),
      Icon(Icons.chevron_right, size: 19, color: context.muted),
    ],
  ),
  onTap: action,
);
