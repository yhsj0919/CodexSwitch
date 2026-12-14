// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:tray_manager/legacy.dart';
import 'package:window_manager/legacy.dart';

import '../models/auth_payload.dart';
import '../models/usage_info.dart';
import '../ui/formatters.dart';

/// 托盘菜单用的账号快照。
class TrayAccountInfo {
  const TrayAccountInfo({
    required this.id,
    required this.name,
    required this.active,
    this.usage,
    this.usageError,
  });

  final String id;
  final String name;
  final bool active;
  final UsageInfo? usage;
  final String? usageError;
}

/// Windows / macOS / Linux：托盘 + 关窗最小化到托盘。
class DesktopShell with WindowListener, TrayListener {
  DesktopShell({
    this.onShow,
    this.onRefreshAll,
    this.onSwitchAccount,
    this.accountsProvider,
  });

  final VoidCallback? onShow;
  final Future<void> Function()? onRefreshAll;
  final Future<void> Function(String accountId)? onSwitchAccount;
  final List<TrayAccountInfo> Function()? accountsProvider;

  bool _ready = false;
  bool _quitting = false;

  static bool get isSupported =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  Future<void> init() async {
    if (!isSupported) return;

    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1100, 720),
        minimumSize: Size(800, 520),
        center: true,
        title: 'Codex Switch',
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );

    windowManager.addListener(this);
    await windowManager.setPreventClose(true);

    trayManager.addListener(this);
    await trayManager.setIcon(_iconPath);
    await trayManager.setToolTip('Codex Switch');
    await rebuildMenu();

    _ready = true;
  }

  String get _iconPath {
    if (Platform.isWindows) return 'assets/tray_icon.ico';
    return 'assets/tray_icon.png';
  }

  List<TrayAccountInfo> get _accounts => accountsProvider?.call() ?? const [];

  Future<void> rebuildMenu() async {
    if (!isSupported) return;
    final accounts = _accounts;
    final items = <MenuItem>[
      MenuItem(key: 'show', label: '显示主窗口'),
      MenuItem(key: 'refresh', label: '刷新全部用量'),
    ];

    if (accounts.isNotEmpty) {
      items.add(MenuItem.separator());
      for (final account in accounts) {
        items.add(_accountSubmenu(account));
      }
    }

    items
      ..add(MenuItem.separator())
      ..add(MenuItem(key: 'quit', label: '退出'));

    await trayManager.setContextMenu(Menu(items: items));
    await _updateToolTip(accounts);
  }

  MenuItem _accountSubmenu(TrayAccountInfo account) {
    final mark = account.active ? ' ✓' : '';
    final name = _clip(account.name, 24);
    final windowLines = trayWindowLines(
      account.usage,
      error: account.usageError,
    );
    final subItems = <MenuItem>[
      for (var i = 0; i < windowLines.length; i++)
        MenuItem(
          key: 'usage_${account.id}_$i',
          label: _clip(windowLines[i], 72),
          disabled: true,
        ),
    ];

    if (account.usage != null && account.usage!.resetCreditsAvailable > 0) {
      subItems.add(
        MenuItem(
          key: 'credits_${account.id}',
          label: '重置卡：${account.usage!.resetCreditsAvailable}',
          disabled: true,
        ),
      );
    }

    subItems
      ..add(MenuItem.separator())
      ..add(
        MenuItem(
          key: 'switch_${account.id}',
          label: account.active ? '当前使用中' : '切换到此账号',
          disabled: account.active,
        ),
      );

    return MenuItem.submenu(
      key: 'account_${account.id}',
      label: '$name$mark',
      submenu: Menu(items: subItems),
    );
  }

  Future<void> _updateToolTip(List<TrayAccountInfo> accounts) async {
    final active = accounts.where((e) => e.active).firstOrNull;
    if (active == null) {
      await trayManager.setToolTip('未选择账号');
      return;
    }
    final usage = trayUsageSummary(active.usage, error: active.usageError);
    await trayManager.setToolTip(
      _clip('${active.name} · $usage', 120),
    );
  }

  static String _clip(String text, int max) {
    if (text.length <= max) return text;
    return '${text.substring(0, max - 1)}…';
  }

  Future<void> showMainWindow() async {
    await windowManager.show();
    await windowManager.setSkipTaskbar(false);
    await windowManager.focus();
    onShow?.call();
  }

  Future<void> hideToTray() async {
    await windowManager.hide();
    await windowManager.setSkipTaskbar(true);
  }

  Future<void> quitApp() async {
    if (_quitting) return;
    _quitting = true;
    try {
      trayManager.removeListener(this);
      await trayManager.destroy();
      windowManager.removeListener(this);
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    } catch (_) {
      exit(0);
    }
  }

  Future<void> dispose() async {
    if (!_ready) return;
    trayManager.removeListener(this);
    windowManager.removeListener(this);
    await trayManager.destroy();
  }

  // --- WindowListener ---

  @override
  void onWindowClose() {
    if (_quitting) return;
    unawaited(hideToTray());
  }

  // --- TrayListener ---

  @override
  void onTrayIconMouseDown() {
    unawaited(showMainWindow());
  }

  @override
  void onTrayIconRightMouseDown() {
    unawaited(() async {
      await rebuildMenu();
      await trayManager.popUpContextMenu();
    }());
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    final key = menuItem.key;
    if (key == null) return;

    switch (key) {
      case 'show':
        unawaited(showMainWindow());
      case 'refresh':
        unawaited(() async {
          await onRefreshAll?.call();
          await rebuildMenu();
        }());
      case 'quit':
        Timer.run(() => unawaited(quitApp()));
      default:
        if (key.startsWith('switch_')) {
          final id = key.substring('switch_'.length);
          unawaited(() async {
            await onSwitchAccount?.call(id);
            await rebuildMenu();
          }());
        }
    }
  }
}

/// 从控制器账号列表生成托盘快照。
List<TrayAccountInfo> trayAccountsFrom(
  List<AccountProfile> accounts, {
  required bool Function(AccountProfile) isActive,
}) {
  return [
    for (final profile in accounts)
      TrayAccountInfo(
        id: profile.id,
        name: profile.name,
        active: isActive(profile),
        usage: profile.lastUsage == null
            ? null
            : UsageInfo.fromJson(profile.lastUsage!),
        usageError: profile.lastUsageError,
      ),
  ];
}
