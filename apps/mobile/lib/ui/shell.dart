import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:cupertino_ui/cupertino_ui.dart' as cupertino;

import '../data/models.dart';
import '../data/lyrics.dart';
import '../data/library.dart';
import '../data/transitions.dart';
import '../playback/player.dart';
import '../playback/queue.dart';
import '../playback/smart_transition.dart';
import 'design.dart';

part 'browse.dart';
part 'ios_browser_home.dart';
part 'timed_mix.dart';
part 'artist_page.dart';
part 'tracks.dart';
part 'playing.dart';
part 'lyrics.dart';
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
  final searchField = TextEditingController();
  final searchFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    searchFocus.addListener(() {
      if (searchFocus.hasFocus && tab != 2) setState(() => tab = 2);
    });
  }

  @override
  void dispose() {
    searchFocus.dispose();
    searchField.dispose();
    super.dispose();
  }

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
    if (iphone && library.connected) {
      return _IPhoneBrowserShell(
        tab: tab,
        searchField: searchField,
        searchFocus: searchFocus,
        selectTab: selectTab,
        onSearch: () => setState(() => tab = 2),
      );
    }
    // Let actual Home artwork and rows pass beneath the iPhone glass chrome.
    // Other tabs and Android retain their existing non-overlaid safe layout.
    final homeUnderlay = iphone && tab == 0 && context.glassEffects;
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
                      padding: EdgeInsets.fromLTRB(gutter, iphone ? 6 : 10, 8, iphone ? 8 : 10),
                      child: Row(
                        children: [
                          if (iphone) ...[
                            const Mark(key: ValueKey('ios-header-mark'), size: 26),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                key: const ValueKey('ios-search-field'),
                                controller: searchField,
                                focusNode: searchFocus,
                                autocorrect: false,
                                textInputAction: TextInputAction.search,
                                decoration: InputDecoration(
                                  hintText: 'Search',
                                  isDense: true,
                                  prefixIcon: const Icon(Icons.search, size: 20),
                                  prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 44),
                                  suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 44),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(26),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(26),
                                    borderSide: BorderSide(color: context.colors.outlineVariant),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(26),
                                    borderSide: BorderSide(color: context.colors.primary),
                                  ),
                                  suffixIcon: searchField.text.isEmpty ? null : IconButton(
                                    tooltip: 'Clear search',
                                    onPressed: () {
                                      searchField.clear();
                                      setState(() => tab = 2);
                                    },
                                    icon: const Icon(Icons.close),
                                  ),
                                ),
                                onTap: () {
                                  if (tab != 2) setState(() => tab = 2);
                                },
                                onChanged: (_) => setState(() => tab = 2),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ] else ...[
                            const Mark(key: ValueKey('header-mark')),
                            const Spacer(),
                          ],
                          if (!iphone && library.offline)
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
                          if (!iphone && library.downloads.isNotEmpty)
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
                            bottom: context.glassEnabled && !homeUnderlay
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
                                2 => _Search(externalTerm: iphone ? searchField.text.trim() : null),
                                3 => const _LibraryPage(),
                                _ => _Home(bottomInset: homeUnderlay ? MediaQuery.paddingOf(context).bottom : 0),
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
        bottomNavigationBar: _bottomChrome(context, iphone, homeUnderlay),
      ),
    );
  }

  Widget _bottomChrome(BuildContext context, bool iphone, bool homeUnderlay) {
    final chrome = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _FloatingMiniPlayer(safe: false, overContent: homeUnderlay),
        _navigation(context, iphone, overContent: homeUnderlay),
      ],
    );
    if (!homeUnderlay) return chrome;
    // One clipped backdrop covers the entire iPhone chrome, including the
    // narrow gap and hardware safe area. The glass controls tint this same
    // defocused scroll content without extra GPU backdrop readbacks.
    return ClipRect(
      child: BackdropFilter(
        key: const ValueKey('ios-home-glass-underlay'),
        filter: ui.ImageFilter.blur(sigmaX: 9, sigmaY: 9),
        child: ColoredBox(color: context.colors.surface.withValues(alpha: .10), child: chrome),
      ),
    );
  }

  Widget _navigation(BuildContext context, bool iphone, {required bool overContent}) {
    final row = Row(
      children: [
        for (final (index, item) in destinations.indexed)
          if (!iphone || index != 2)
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
                      padding: EdgeInsets.symmetric(vertical: iphone ? 8 : 10),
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
    );
    if (iphone) {
      // Only the navigation capsule floats. The safe area is OUTSIDE its
      // rounded rim, rather than a large full-width glass rectangle.
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 6),
          child: Material(
            key: const ValueKey('docked-navigation'),
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(28),
            clipBehavior: Clip.antiAlias,
            child: GlassPanel(radius: 28, control: true, overContent: overContent, child: row),
          ),
        ),
      );
    }
    return Material(
      key: const ValueKey('docked-navigation'),
      color: Colors.transparent,
      child: GlassPanel(radius: 0, control: true, child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [const Divider(), row],
        ),
      )),
    );
  }

}

class _Screen extends StatelessWidget {
  const _Screen(
    this.title,
    this.child, {
    this.actions = const [],
    this.player = true,
    this.centerTitle = false,
  });
  final String title;
  final Widget child;
  final List<Widget> actions;
  final bool player;
  final bool centerTitle;
  @override
  Widget build(BuildContext context) {
    final glassTransport = player && context.glassEnabled &&
        Theme.of(context).platform == TargetPlatform.iOS;
    return Scaffold(
    // iOS's glass transport can only show artwork if the backdrop extends
    // beneath it. The injected body inset keeps scrollable content reachable.
    extendBody: glassTransport,
    appBar: AppBar(
      actions: actions,
      titleSpacing: 0,
      centerTitle: centerTitle,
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
            child: glassTransport ? Builder(builder: (context) => Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
              child: child,
            )) : child,
          ),
        ),
      ),
    ),
    bottomNavigationBar: player ? const _FloatingMiniPlayer() : null,
    );
  }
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
