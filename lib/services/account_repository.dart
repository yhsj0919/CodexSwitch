import '../models/auth_payload.dart';
import '../models/account_identity.dart';
import '../models/usage_info.dart';
import 'auth_file_service.dart';
import 'usage_alert_service.dart';
import 'usage_api.dart';

enum ImportDecision { imported, updated, cancelled, skippedSame }

class ImportResult {
  const ImportResult({
    required this.decision,
    this.profile,
    this.message,
  });

  final ImportDecision decision;
  final dynamic profile;
  final String? message;
}

class AccountRepository {
  AccountRepository({
    AuthFileService? authFiles,
    AccountsStore? store,
    UsageApi? usageApi,
    this.alerts,
  })  : _authFiles = authFiles ?? AuthFileService(),
        _store = store ?? AccountsStore(),
        _usageApi = usageApi ?? UsageApi();

  final AuthFileService _authFiles;
  final AccountsStore _store;
  final UsageApi _usageApi;
  final UsageAlertService? alerts;

  List<AccountProfile> _accounts = [];
  String? activeFingerprint;

  List<AccountProfile> get accounts => List.unmodifiable(_accounts);

  Future<void> load() async {
    await _authFiles.ensureSwitchDir();
    final raw = await _store.loadRaw();
    _accounts = raw.map(AccountProfile.fromJson).toList();
    await syncActiveMarker();
  }

  Future<void> persist() async {
    await _store.saveRaw(_accounts.map((e) => e.toJson()).toList());
  }

  Future<void> syncActiveMarker() async {
    final current = await _authFiles.readCurrent();
    activeFingerprint = current?.identity.fingerprint;
  }

  bool isActive(AccountProfile profile) =>
      activeFingerprint != null &&
      profile.identity.fingerprint == activeFingerprint;

  AccountProfile? findByIdentity(AccountIdentity identity) {
    final fp = identity.fingerprint;
    if (fp == 'unknown') return null;
    for (final account in _accounts) {
      if (account.identity.fingerprint == fp) return account;
    }
    return null;
  }

  Future<AuthPayload?> readCurrentAuth() => _authFiles.readCurrent();

  Future<AuthPayload> parseAuthFile(String path) =>
      _authFiles.parseFromPath(path);

  Future<AuthPayload> parseAuthText(String text) =>
      _authFiles.parseFromText(text);

  String suggestName(AuthPayload auth) => _authFiles.suggestNameFromAuth(auth);

  /// [forceUpdate] 为 true 时，已存在账号直接覆盖凭证。
  Future<AccountProfile> upsertFromAuth({
    required AuthPayload auth,
    required String name,
    bool forceUpdate = true,
  }) async {
    final existing = findByIdentity(auth.identity);
    if (existing != null) {
      if (!forceUpdate) {
        return existing;
      }
      final updated = existing.copyWith(
        name: name.trim().isEmpty ? existing.name : name.trim(),
        auth: auth,
        updatedAt: DateTime.now().toUtc(),
        clearUsageError: true,
      );
      _replace(updated);
      await persist();
      return updated;
    }

    final created = AccountProfile.create(
      name: name.trim().isEmpty ? suggestName(auth) : name.trim(),
      auth: auth,
    );
    _accounts = [..._accounts, created];
    await persist();
    return created;
  }

  Future<void> rename(String id, String name) async {
    final index = _accounts.indexWhere((e) => e.id == id);
    if (index < 0) return;
    _accounts = [
      ..._accounts.sublist(0, index),
      _accounts[index].copyWith(name: name.trim()),
      ..._accounts.sublist(index + 1),
    ];
    await persist();
  }

  Future<void> remove(String id) async {
    _accounts = _accounts.where((e) => e.id != id).toList();
    await persist();
  }

  Future<List<String>> detectRunningClients() =>
      _authFiles.detectRunningCodexClients();

  Future<void> switchTo(AccountProfile profile) async {
    await _authFiles.backupCurrentBeforeSwitch();
    // 切换前若当前登录未收录，自动备份到档案（可选增强：调用方处理）
    await _authFiles.writeCurrent(profile.auth);
    await syncActiveMarker();
  }

  /// 若当前磁盘凭证比档案更新且同账号，回写档案。
  Future<AccountProfile?> autoSyncCurrentIfKnown() async {
    final current = await _authFiles.readCurrent();
    if (current == null) return null;
    final existing = findByIdentity(current.identity);
    if (existing == null) return null;

    final currentRefresh = current.lastRefresh;
    final savedRefresh = existing.auth.lastRefresh;
    final shouldUpdate = currentRefresh != null &&
        (savedRefresh == null || currentRefresh.isAfter(savedRefresh));

    if (!shouldUpdate) return existing;

    final updated = existing.copyWith(
      auth: current,
      updatedAt: DateTime.now().toUtc(),
    );
    _replace(updated);
    await persist();
    return updated;
  }

  Future<AccountProfile> refreshUsage(AccountProfile profile) async {
    final previous = profile.lastUsage == null
        ? null
        : UsageInfo.fromJson(profile.lastUsage!);
    try {
      final result = await _usageApi.fetchUsage(profile.auth);
      var next = profile;
      if (result.refreshedAuth != null) {
        next = next.copyWith(
          auth: result.refreshedAuth,
          updatedAt: DateTime.now().toUtc(),
        );
        // 若该账号正是当前登录，同步写回 auth.json
        if (isActive(profile)) {
          await _authFiles.writeCurrent(result.refreshedAuth!);
        }
      }
      next = next.copyWith(
        lastUsage: result.usage.raw,
        lastUsageAt: DateTime.now().toUtc(),
        cachedPlanType: result.usage.planType ?? next.cachedPlanType,
        cachedEmail: result.usage.email ?? next.cachedEmail,
        clearUsageError: true,
      );
      _replace(next);
      await persist();
      try {
        await alerts?.evaluate(
          profile: next,
          previous: previous,
          current: result.usage,
        );
      } catch (_) {
        // 通知失败不影响用量刷新
      }
      return next;
    } catch (e) {
      final failed = profile.copyWith(
        lastUsageError: e.toString(),
        lastUsageAt: DateTime.now().toUtc(),
      );
      _replace(failed);
      await persist();
      rethrow;
    }
  }

  Future<void> refreshAllUsage({
    void Function(int done, int total)? onProgress,
  }) async {
    final total = _accounts.length;
    for (var i = 0; i < _accounts.length; i++) {
      try {
        await refreshUsage(_accounts[i]);
      } catch (_) {
        // 单个失败已写入 lastUsageError
      }
      onProgress?.call(i + 1, total);
    }
  }

  /// 为即将过期的账号静默续期 access_token；返回成功续期数量。
  Future<int> renewExpiringTokens() async {
    var renewed = 0;
    for (final profile in List<AccountProfile>.from(_accounts)) {
      try {
        final fresh = await _usageApi.ensureFreshTokens(profile.auth);
        if (fresh == null) continue;
        final next = profile.copyWith(
          auth: fresh,
          updatedAt: DateTime.now().toUtc(),
        );
        _replace(next);
        if (isActive(profile)) {
          await _authFiles.writeCurrent(fresh);
        }
        renewed++;
      } catch (_) {
        // 单个续期失败不影响其他账号；下次周期再试。
      }
    }
    if (renewed > 0) await persist();
    return renewed;
  }

  UsageInfo? usageOf(AccountProfile profile) {
    final raw = profile.lastUsage;
    if (raw == null) return null;
    return UsageInfo.fromJson(raw);
  }

  void _replace(AccountProfile profile) {
    final index = _accounts.indexWhere((e) => e.id == profile.id);
    if (index < 0) {
      _accounts = [..._accounts, profile];
      return;
    }
    _accounts = [
      ..._accounts.sublist(0, index),
      profile,
      ..._accounts.sublist(index + 1),
    ];
  }

  void dispose() => _usageApi.dispose();
}
