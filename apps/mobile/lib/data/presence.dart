import 'dart:async';
import 'dart:math';

import 'models.dart';

/// Read-only status reporting for one signed-in app instance. No queue control.
class PlaybackPresence {
  PlaybackPresence({
    required this.send,
    required this.snapshot,
    required this.show,
    required this.label,
    this.interval = const Duration(seconds: 15),
  }) : device = _deviceId();

  static String _deviceId() {
    final random = Random.secure();
    return List.generate(16, (_) => random.nextInt(256))
        .map((n) => n.toRadixString(16).padLeft(2, '0')).join();
  }

  final Future<Json> Function(Json) send;
  final Json Function() snapshot;
  final void Function(String?) show;
  final String label, device;
  final Duration interval;
  Timer? _timer, _change;
  String? _last;
  bool _active = false, _pending = false, _again = false;

  void start() {
    _active = true;
    _timer = Timer.periodic(interval, (_) => unawaited(refresh()));
    unawaited(refresh());
  }

  String _key(Json value) => '${value['state']}:${value['track']}';

  void changed() {
    if (!_active || _key(snapshot()) == _last) return;
    _change?.cancel();
    _change = Timer(const Duration(milliseconds: 200), () => unawaited(refresh()));
  }

  Future<void> refresh() async {
    if (!_active) return;
    if (_pending) {
      _again = true;
      return;
    }
    _pending = true;
    final value = snapshot();
    _last = _key(value);
    try {
      final result = await send({'device': device, 'label': label, ...value});
      if (_active) show(describePresence(result));
    } catch (_) {
      if (_active) show(null);
    } finally {
      _pending = false;
      if (_again && _active) {
        _again = false;
        unawaited(refresh());
      }
    }
  }

  void stop() {
    _active = false;
    _timer?.cancel();
    _change?.cancel();
    // Closing or losing the connection expires server presence automatically.
  }
}

String? describePresence(Json result) {
  final list = result['devices'];
  if (list is! List || list.isEmpty) return null;
  final first = list.first;
  if (first is! Map || first['track'] is! Map) return null;
  final title = first['track']['title'], device = first['label'];
  if (title is! String || device is! String) return null;
  final state = switch (first['state']) {
    'playing' => 'Playing on another device',
    'buffering' => 'Buffering on another device',
    'paused' => 'Paused on another device',
    _ => null,
  };
  if (state == null) return null;
  return '$state · $device · $title'
      '${list.length > 1 ? ' (+${list.length - 1} more)' : ''}';
}
