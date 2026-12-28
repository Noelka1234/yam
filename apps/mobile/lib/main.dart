import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:material_ui/material_ui.dart';

import 'data/device.dart';
import 'data/library.dart';
import 'playback/output.dart';
import 'playback/player.dart';
import 'ui/connect.dart';
import 'ui/design.dart';
import 'ui/shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Android media playback and decoded cover art share a small memory
  // budget on older phones. Cap the *evictable* Flutter image cache (live
  // visible images remain pinned) rather than lowering artwork resolution.
  if (Platform.isAndroid) {
    PaintingBinding.instance.imageCache.maximumSizeBytes = 64 * 1024 * 1024;
  }
  final player = await AudioService.init(
    builder: () => YamPlayer(NativeOutput()),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'dev.noelka.yam.playback',
      androidNotificationChannelName: 'Yam playback',
      androidNotificationIcon: 'drawable/ic_audio',
    ),
  );
  final session = await AudioSession.instance;
  await session.configure(const AudioSessionConfiguration.music());
  final library = Library(DeviceStore(), player);
  runApp(YamApp(library));
  await library.initialize();
}

class YamApp extends StatefulWidget {
  const YamApp(this.library, {super.key, this.previewHome});
  final Library library;
  // Only the separate debug simulator entry point supplies this.
  final Widget? previewHome;
  @override
  State<YamApp> createState() => _YamAppState();
}

class _YamAppState extends State<YamApp> with WidgetsBindingObserver {
  final messenger = GlobalKey<ScaffoldMessengerState>();
  ThemeData? _theme;
  String? _themeId;
  Brightness? _system;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.library.message = widget.library.player.message = (text) {
      messenger.currentState
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
    };
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final library = widget.library;
    if (!library.connected) return;
    if (state == AppLifecycleState.resumed) {
      library.refreshPresence();
      unawaited(library.guard(() => library.refresh(all: false)));
    } else if (state == AppLifecycleState.paused && library.player.playing) {
      unawaited(library.player.save());
    }
  }

  @override
  void dispose() {
    widget.library.message = widget.library.player.message = null;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final library = widget.library;
    return Store(
      library: library,
      child: ListenableBuilder(
        listenable: library,
        builder: (context, _) {
          final id = library.appearance;
          final system = MediaQuery.platformBrightnessOf(context);
          if (_theme == null || _themeId != id || _system != system) {
            _theme = yamTheme(id, system: system);
            _themeId = id;
            _system = system;
          }
          return MaterialApp(
            key: ValueKey(library.profile?.key),
            title: 'Yam',
            scaffoldMessengerKey: messenger,
            theme: _theme,
            themeAnimationStyle: AnimationStyle.noAnimation,
            debugShowCheckedModeBanner: false,
            home: widget.previewHome ?? (library.connected
                ? const Shell()
                : library.loading
                ? const Scaffold(
                    body: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Mark(size: 48),
                          SizedBox(height: 32),
                          SizedBox(
                            width: 120,
                            child: LinearProgressIndicator(),
                          ),
                        ],
                      ),
                    ),
                  )
                : const ConnectPage()),
          );
        },
      ),
    );
  }
}
