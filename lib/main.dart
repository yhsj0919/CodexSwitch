import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lemon_ui/lemon_ui.dart';

import 'services/desktop_shell.dart';
import 'services/local_notify_service.dart';
import 'state/account_controller.dart';
import 'ui/app_theme.dart';
import 'ui/home_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final notify = LocalNotifyService();
  final controller = AccountController.withNotify(notify);
  DesktopShell? shell;
  if (DesktopShell.isSupported) {
    shell = DesktopShell(
      onRefreshAll: () async {
        if (controller.accounts.isEmpty) return;
        await controller.refreshAll();
      },
      onSwitchAccount: (id) async {
        final profile =
            controller.accounts.where((e) => e.id == id).firstOrNull;
        if (profile == null || controller.isActive(profile)) return;
        await controller.switchTo(profile);
      },
      accountsProvider: () => trayAccountsFrom(
        controller.accounts,
        isActive: controller.isActive,
      ),
    );
    notify.onClick = () {
      unawaited(shell?.showMainWindow());
    };
  }

  await shell?.init();

  runApp(
    CodexSwitchApp(
      controller: controller,
      desktopShell: shell,
    ),
  );
}

class CodexSwitchApp extends StatefulWidget {
  const CodexSwitchApp({
    super.key,
    required this.controller,
    this.desktopShell,
  });

  final AccountController controller;
  final DesktopShell? desktopShell;

  @override
  State<CodexSwitchApp> createState() => _CodexSwitchAppState();
}

class _CodexSwitchAppState extends State<CodexSwitchApp> {
  Timer? _trayDebounce;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onAccountsChanged);
  }

  void _onAccountsChanged() {
    _trayDebounce?.cancel();
    _trayDebounce = Timer(const Duration(milliseconds: 400), () {
      unawaited(widget.desktopShell?.rebuildMenu());
    });
  }

  @override
  void dispose() {
    _trayDebounce?.cancel();
    widget.controller.removeListener(_onAccountsChanged);
    widget.desktopShell?.dispose();
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Codex Switch',
      debugShowCheckedModeBanner: false,
      theme: AppThemes.materialLight,
      builder: (context, child) {
        return HyperDeviceDetector(
          builder: (context, deviceType, _) {
            return HyperTheme(
              data: AppThemes.hyperLight,
              duration: Duration.zero,
              child: child ?? const SizedBox.shrink(),
            );
          },
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: HomePage(controller: widget.controller),
    );
  }
}
