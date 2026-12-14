import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:local_notifier/local_notifier.dart';

/// Windows / macOS / Linux 本地通知。
class LocalNotifyService {
  LocalNotifyService();

  VoidCallback? onClick;

  bool _ready = false;
  int _seq = 0;

  static bool get isSupported =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  Future<void> init() async {
    if (!isSupported || _ready) return;
    await localNotifier.setup(
      appName: 'Codex Switch',
      shortcutPolicy: ShortcutPolicy.requireCreate,
    );
    _ready = true;
  }

  Future<void> show({
    required String title,
    required String body,
  }) async {
    if (!_ready) await init();
    if (!_ready) return;

    _seq += 1;
    final notification = LocalNotification(
      identifier: 'codex_switch_$_seq',
      title: title,
      body: body,
    );
    notification.onClick = () => onClick?.call();
    await notification.show();
  }
}
