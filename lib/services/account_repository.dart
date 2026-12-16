import '../models/auth_payload.dart';
import '../models/account_identity.dart';
import '../models/usage_info.dart';
import 'auth_file_service.dart';
import 'rotated_tokens.dart';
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
  Future<void> _tail = Future<void>.value();

  List<AccountProfile> get accounts => List.unmodifiable(_accounts);

  Future<T> _synchronized<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> load() => _synchronized(_load);

  Future<void> _load() async {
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
  }) {
    return _synchronized(
      () => _upsertFromAuth(auth: auth, name: name, forceUpdate: forceUpdate),
    );
  }

  Future<AccountProfile> _upsertFromAuth({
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

  Future<void> rename(String id, String name) {
    return _synchronized(() => _rename(id, name));
  }

  Future<void> _rename(String id, String name) async {
    final index = _accounts.indexWhere((e) => e.id == id);
    if (index < 0) return;
    _accounts = [
      ..._accounts.sublist(0, index),
      _accounts[index].copyWith(name: name.trim()),
      ..._accounts.sublist(index + 1),
    ];
    await persist();
  }

  Future<void> remove(String id) => _synchronized(() => _remove(id));

  Future<void> _remove(String id) async {
    _accounts = _accounts.where((e) => e.id != id).toList();
    await persist();
  }

  Future<List<String>> detectRunningClients() =>
      _authFiles.detectRunningCodexClients();

  Future<void> switchTo(AccountProfile profile) {
    return _synchronized(() => _switchTo(profile));
  }

  Future<void> _switchTo(AccountProfile profile) async {
    await _authFiles.backupCurrentBeforeSwitch();
    // 切换前若当前登录未收录，自动备份到档案（可选增强：调用方处理）
    await _authFiles.writeCurrent(profile.auth);
    await syncActiveMarker();
  }

  /// 若当前磁盘凭证比档案更新且同账号，回写档案。
  Future<AccountProfile?> autoSyncCurrentIfKnown() {
    return _synchronized(_autoSyncCurrentIfKnown);
  }

  Future<AccountProfile?> _autoSyncCurrentIfKnown() async {
    final current = await _authFiles.readCurrent();
    if (current == null) return null;
    final existing = findByIdentity(current.identity);
    if (existing == null) return null;

    final currentRefresh = current.lastRefresh;
    final savedRefresh = existing.auth.lastRefresh;
    final shouldUpdate = currentRefresh != null &&
        (savedRefresh == null || currentRefresh.isAfter(savedRefresh));

    if (!shouldUpdate) return existing;

    _accounts = applyRotatedRefresh(
      accounts: _accounts,
      originId: existing.id,
      refreshed: current,
    );
    await persist();
    return _findById(existing.id) ?? existing.copyWith(auth: current);
  }

  Future<AccountProfile> refreshUsage(AccountProfile profile) {
    return _synchronized(() => _refreshUsage(profile));
  }

  Future<AccountProfile> _refreshUsage(AccountProfile profile) async {
    final current = await _adoptNewerDiskAuth(profile);
    final previous = current.lastUsage == null
        ? null
        : UsageInfo.fromJson(current.lastUsage!);
    final oldRefresh = current.auth.refreshToken ?? '';
    try {
      final result = await _usageApi.fetchUsage(
        current.auth,
        onRefreshed: (next) => _commitRefresh(current.id, next),
      );
      final base = _findById(current.id) ?? current;
      var next = base;
      if (result.refreshedAuth != null) {
        next = next.copyWith(
          auth: result.refreshedAuth,
          updatedAt: DateTime.now().toUtc(),
        );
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
      if (result.refreshedAuth != null && isActive(next)) {
        await _writeBackIfSameSeat(next.auth);
      }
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
      var latest = _findById(current.id) ?? current;
      if (e is UsageApiException && e.refreshedAuth != null) {
        latest = latest.copyWith(
          auth: e.refreshedAuth,
          updatedAt: DateTime.now().toUtc(),
        );
        _accounts = applyRotatedRefresh(
          accounts: _accounts,
          originId: current.id,
          refreshed: e.refreshedAuth!,
        );
        latest = _findById(current.id) ?? latest;
      }
      final failed = latest.copyWith(
        lastUsageError: e.toString(),
        lastUsageAt: DateTime.now().toUtc(),
      );
      _replace(failed);
      await persist();
      if (failed.auth.refreshToken != oldRefresh && isActive(failed)) {
        await _writeBackIfSameSeat(failed.auth);
      }
      rethrow;
    }
  }

  Future<void> refreshAllUsage({
    void Function(int done, int total)? onProgress,
  }) {
    return _synchronized(() => _refreshAllUsage(onProgress: onProgress));
  }

  Future<void> _refreshAllUsage({
    void Function(int done, int total)? onProgress,
  }) async {
    final ids = _accounts.map((e) => e.id).toList();
    final total = ids.length;
    for (var i = 0; i < ids.length; i++) {
      final profile = _findById(ids[i]);
      if (profile != null) {
        try {
          await _refreshUsage(profile);
        } catch (_) {
          // 单个失败已写入 lastUsageError
        }
      }
      onProgress?.call(i + 1, total);
    }
  }

  /// 为即将过期的账号静默续期 access_token；返回成功续期数量。
  Future<int> renewExpiringTokens() => _synchronized(_renewExpiringTokens);

  Future<int> _renewExpiringTokens() async {
    var renewed = 0;
    final ids = _accounts.map((e) => e.id).toList();
    for (final id in ids) {
      final profile = _findById(id);
      if (profile == null) continue;
      try {
        final current = await _adoptNewerDiskAuth(profile);
        final fresh = await _usageApi.ensureFreshTokens(current.auth);
        if (fresh == null) continue;
        await _commitRefresh(current.id, fresh);
        renewed++;
      } catch (_) {
        // 单个续期失败不影响其他账号；下次周期再试。
      }
    }
    return renewed;
  }

  Future<void> _commitRefresh(
    String originId,
    AuthPayload refreshed,
  ) async {
    _accounts = applyRotatedRefresh(
      accounts: _accounts,
      originId: originId,
      refreshed: refreshed,
    );
    await persist();
    final origin = _findById(originId);
    if (origin != null && isActive(origin)) {
      await _writeBackIfSameSeat(origin.auth);
    }
  }

  /// 当前登录若已被 Codex 轮换过，采用磁盘上更新的凭证，避免再用废 refresh_token。
  Future<AccountProfile> _adoptNewerDiskAuth(AccountProfile profile) async {
    await syncActiveMarker();
    final latest = _findById(profile.id) ?? profile;
    if (!isActive(latest)) return latest;
    final disk = await _authFiles.readCurrent();
    if (disk == null) return latest;
    if (disk.identity.fingerprint != latest.identity.fingerprint) {
      return latest;
    }
    final diskRefresh = disk.lastRefresh;
    final savedRefresh = latest.auth.lastRefresh;
    final diskIsNewer = diskRefresh != null &&
        (savedRefresh == null || diskRefresh.isAfter(savedRefresh));
    if (!diskIsNewer) {
      final diskRt = disk.refreshToken;
      final savedRt = latest.auth.refreshToken;
      if (savedRt != null &&
          savedRt.isNotEmpty &&
          diskRt != savedRt) {
        await _writeBackIfSameSeat(latest.auth);
      }
      return latest;
    }
    _accounts = applyRotatedRefresh(
      accounts: _accounts,
      originId: latest.id,
      refreshed: disk,
    );
    await persist();
    return _findById(latest.id) ?? latest.copyWith(auth: disk);
  }

  Future<void> _writeBackIfSameSeat(AuthPayload auth) async {
    final disk = await _authFiles.readCurrent();
    if (disk == null) return;
    if (disk.identity.fingerprint != auth.identity.fingerprint) return;
    await _authFiles.writeCurrent(auth);
  }

  AccountProfile? _findById(String id) {
    for (final account in _accounts) {
      if (account.id == id) return account;
    }
    return null;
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
