import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/auth_payload.dart';
import '../services/account_repository.dart';
import '../services/codex_home.dart';
import '../services/local_notify_service.dart';
import '../services/usage_alert_service.dart';

class AccountController extends ChangeNotifier {
  AccountController._(this._repo, this._notify);

  factory AccountController.withNotify(LocalNotifyService notify) {
    return AccountController._(
      AccountRepository(alerts: UsageAlertService(notify)),
      notify,
    );
  }

  final AccountRepository _repo;
  final LocalNotifyService _notify;

  /// 应用在运行（含托盘）时定期检查并续期即将过期的 token。
  static const _tokenRenewInterval = Duration(minutes: 20);

  /// 用量轮询间隔：提高托盘/界面实时性。
  static const _usagePollInterval = Duration(minutes: 1);

  Timer? _tokenRenewTimer;
  Timer? _usagePollTimer;
  bool _renewingTokens = false;

  bool loading = true;
  bool refreshing = false;
  String? statusMessage;
  String? errorMessage;
  int refreshDone = 0;
  int refreshTotal = 0;

  List<AccountProfile> get accounts => _repo.accounts;
  String get codexHome => CodexHome.resolve();
  String get authPath => CodexHome.authPath;

  Future<void> init() async {
    loading = true;
    errorMessage = null;
    notifyListeners();
    try {
      await _notify.init();
      await _repo.load();
      await _repo.syncActiveMarker();
      await _repo.autoSyncCurrentIfKnown();
      statusMessage = '已加载 ${accounts.length} 个账号';
    } catch (e) {
      errorMessage = '加载失败：$e';
    } finally {
      loading = false;
      notifyListeners();
    }
    _startTokenRenewLoop();
    _startUsagePollLoop();
    unawaited(renewTokensIfNeeded(silent: true));
    unawaited(refreshAll(silent: true));
  }

  LocalNotifyService get notify => _notify;

  void _startTokenRenewLoop() {
    _tokenRenewTimer?.cancel();
    _tokenRenewTimer = Timer.periodic(_tokenRenewInterval, (_) {
      unawaited(renewTokensIfNeeded(silent: true));
    });
  }

  void _startUsagePollLoop() {
    _usagePollTimer?.cancel();
    _usagePollTimer = Timer.periodic(_usagePollInterval, (_) {
      unawaited(refreshAll(silent: true));
    });
  }

  /// 为快过期的账号续期；[silent] 为 true 时仅在有实际续期/失败时更新状态文案。
  Future<void> renewTokensIfNeeded({bool silent = false}) async {
    if (_renewingTokens || accounts.isEmpty) return;
    _renewingTokens = true;
    try {
      final count = await _repo.renewExpiringTokens();
      if (count > 0) {
        statusMessage = '已自动续期 $count 个账号的登录凭证';
        notifyListeners();
      } else if (!silent) {
        statusMessage = '登录凭证均在有效期内';
        notifyListeners();
      }
    } catch (e) {
      if (!silent) {
        statusMessage = '自动续期失败：$e';
        notifyListeners();
      }
    } finally {
      _renewingTokens = false;
    }
  }

  bool isActive(AccountProfile profile) => _repo.isActive(profile);

  /// 一键导入当前登录：先给调用方预览信息，由 UI 确认后再 commit。
  Future<CurrentImportPreview> previewImportCurrent() async {
    final current = await _repo.readCurrentAuth();
    if (current == null) {
      throw StateError('未找到当前登录文件：\n$authPath');
    }
    final existing = _repo.findByIdentity(current.identity);
    return CurrentImportPreview(
      auth: current,
      existing: existing,
      suggestedName: existing?.name ?? _repo.suggestName(current),
    );
  }

  Future<AccountProfile> commitImport({
    required AuthPayload auth,
    required String name,
    bool updateIfExists = true,
  }) async {
    final existed = _repo.findByIdentity(auth.identity) != null;
    final profile = await _repo.upsertFromAuth(
      auth: auth,
      name: name,
      forceUpdate: updateIfExists,
    );
    await _repo.syncActiveMarker();
    statusMessage =
        existed ? '已更新账号「${profile.name}」' : '已导入账号「${profile.name}」';
    notifyListeners();
    try {
      await _repo.refreshUsage(profile);
      statusMessage = '「${profile.name}」用量已更新';
    } catch (e) {
      statusMessage = '已保存「${profile.name}」，用量查询失败：$e';
    }
    notifyListeners();
    return profile;
  }

  Future<AuthPayload> parseFile(String path) => _repo.parseAuthFile(path);

  Future<AuthPayload> parseText(String text) => _repo.parseAuthText(text);

  Future<void> rename(AccountProfile profile, String name) async {
    await _repo.rename(profile.id, name);
    statusMessage = '已重命名为「$name」';
    notifyListeners();
  }

  Future<void> remove(AccountProfile profile) async {
    await _repo.remove(profile.id);
    statusMessage = '已删除「${profile.name}」';
    notifyListeners();
  }

  Future<void> switchTo(AccountProfile profile) async {
    final running = await _repo.detectRunningClients();
    await _repo.switchTo(profile);
    if (running.isNotEmpty) {
      statusMessage =
          '已切换到「${profile.name}」。检测到仍在运行：${running.join("、")}，请重启后再用。';
    } else {
      statusMessage = '已切换到「${profile.name}」。请重启 Codex 使登录生效。';
    }
    notifyListeners();
  }

  Future<void> refreshOne(AccountProfile profile) async {
    try {
      await _repo.refreshUsage(profile);
      statusMessage = '「${profile.name}」用量已刷新';
    } catch (e) {
      statusMessage = '「${profile.name}」刷新失败：$e';
    }
    notifyListeners();
  }

  Future<void> refreshAll({bool silent = false}) async {
    if (accounts.isEmpty || refreshing) return;
    refreshing = true;
    refreshDone = 0;
    refreshTotal = accounts.length;
    if (!silent) {
      statusMessage = '正在刷新全部账号用量…';
    }
    notifyListeners();
    await _repo.refreshAllUsage(
      onProgress: (done, total) {
        refreshDone = done;
        refreshTotal = total;
        if (!silent) {
          statusMessage = '正在刷新用量 $done / $total';
        }
        notifyListeners();
      },
    );
    refreshing = false;
    if (!silent) {
      statusMessage = '全部账号用量已刷新';
    }
    notifyListeners();
  }

  Future<void> syncFromDisk() async {
    await _repo.autoSyncCurrentIfKnown();
    await _repo.syncActiveMarker();
    statusMessage = '已同步当前磁盘登录状态';
    notifyListeners();
  }

  @override
  void dispose() {
    _tokenRenewTimer?.cancel();
    _tokenRenewTimer = null;
    _usagePollTimer?.cancel();
    _usagePollTimer = null;
    _repo.dispose();
    super.dispose();
  }
}

class CurrentImportPreview {
  const CurrentImportPreview({
    required this.auth,
    required this.existing,
    required this.suggestedName,
  });

  final AuthPayload auth;
  final AccountProfile? existing;
  final String suggestedName;

  bool get alreadySaved => existing != null;
}
