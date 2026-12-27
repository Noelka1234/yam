import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../playback/player.dart';
import '../playback/queue.dart';
import 'design.dart';

part 'browse.dart';
part 'tracks.dart';
part 'playing.dart';
part 'settings.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int tab = 0;
  static const destinations = [
    (Icons.home_outlined, Icons.home_rounded, 'Home'),
    (Icons.album_outlined, Icons.album, 'Mixes'),
    (Icons.search, Icons.search, 'Search'),
    (Icons.library_music_outlined, Icons.library_music, 'Library'),
  ];
  @override
  Widget build(BuildContext context) {
    final library = context.library;
    if (!library.connected) return const SizedBox.shrink();
    return PopScope(
      canPop: tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && tab != 0) setState(() => tab = 0);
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
                          const Mark(),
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
                              backgroundColor: context.glassEnabled
                                  ? Colors.transparent
                                  : context.colors.primary,
                              foregroundColor: context.glassEnabled
                                  ? context.colors.onSurface
                                  : context.colors.onPrimary,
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
                                _ => const _Home(),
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
        bottomNavigationBar: Padding(
          padding: context.glassEnabled
              ? const EdgeInsets.fromLTRB(10, 0, 10, 8)
              : EdgeInsets.zero,
          child: GlassPanel(
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const _MiniPlayer(safe: false),
                  const Divider(),
                  Row(
                    children: [
                      for (final (index, item) in destinations.indexed)
                        Expanded(
                          child: Semantics(
                            selected: tab == index,
                            button: true,
                            label: item.$3,
                            child: ExcludeSemantics(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(20),
                                onTap: () {
                                  FocusManager.instance.primaryFocus?.unfocus();
                                  setState(() => tab = index);
                                  if (index == 1 ||
                                      index == 0 && !library.offline) {
                                    unawaited(
                                      library.guard(
                                        () => library.refresh(all: false),
                                      ),
                                    );
                                  }
                                },
                                child: GlassNavSurface(
                                  selected: tab == index,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 10,
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          tab == index ? item.$2 : item.$1,
                                          size: 24,
                                          color: tab == index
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
                                            color: tab == index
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
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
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
    bottomNavigationBar: player ? GlassPanel(child: const _MiniPlayer()) : null,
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
}) {
  final tile = ListTile(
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
  return context.glassEnabled
      ? Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: GlassNavSurface(selected: false, child: tile),
        )
      : tile;
}
