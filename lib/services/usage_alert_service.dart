import '../models/auth_payload.dart';
import '../models/usage_info.dart';
import '../ui/formatters.dart';
import 'local_notify_service.dart';

/// 用量 / 订阅 / 重置卡本地提醒。
///
/// 原则：
/// - 订阅/窗口「快到期」只在**还有可用量**时催；已经用完的不反复催到期。
/// - 某个窗口用尽且无重置卡：本轮只提示一次。
/// - 有重置卡且额度紧：多次催「去点重置」（不会自动用）。
/// - 无有效订阅时不催重置卡到期。
/// - 倒计时类：提前 [expireLead]；>2h 每小时；最后 2h 每半小时。
class UsageAlertService {
  UsageAlertService(this._notify);

  final LocalNotifyService _notify;

  /// 订阅 / 重置卡到期：提前多久开始提醒。
  static const expireLead = Duration(hours: 6);

  /// 短用量窗口（如 5 小时）重置：只在最后这段提醒。
  static const shortWindowResetLead = Duration(minutes: 45);

  /// 额度紧时催「去用重置卡」的间隔（卡不会自动消耗）。
  static const useResetCardInterval = Duration(minutes: 20);

  /// 视为「还有可用量」的最低剩余比例。
  static const usableRemainingRatio = 0.05;

  /// 「将尽」但仍可催着用的区间上限。
  static const lowRemainingRatio = 0.15;

  /// 视为「已用完」的剩余比例。
  static const depletedRemainingRatio = 0.02;

  final Map<String, DateTime> _lastFired = {};

  Future<void> evaluate({
    required AccountProfile profile,
    required UsageInfo? previous,
    required UsageInfo? current,
  }) async {
    if (current == null) return;
    if (previous == null) return;

    await _checkWindow(
      profile: profile,
      kind: 'primary',
      previous: previous.primary,
      current: current.primary,
      usage: current,
    );
    await _checkWindow(
      profile: profile,
      kind: 'secondary',
      previous: previous.secondary,
      current: current.secondary,
      usage: current,
    );
    await _checkSubscription(profile, current);
    await _checkResetCredits(profile, current);
  }

  Future<void> _checkWindow({
    required AccountProfile profile,
    required String kind,
    required UsageWindow? previous,
    required UsageWindow? current,
    required UsageInfo usage,
  }) async {
    if (current == null) return;
    final name = profile.name;
    final label = windowRemainingLabel(current).replaceAll('剩余', '');
    final remaining = remainingRatioOf(current);
    final cycleKey = current.resetAt?.toIso8601String() ??
        '${current.limitWindowSeconds}:${current.usedPercent.round()}';

    if (_didReset(previous, current)) {
      final key = 'reset_done:${profile.id}:$kind:$cycleKey';
      if (_tryFire(key, cooldown: const Duration(hours: 12))) {
        await _notify.show(
          title: '额度已重置 · $name',
          body: '$label窗口已恢复，当前剩余 '
              '${(remaining * 100).round()}%',
        );
      }
    }

    final tight = _isDepleted(current) ||
        usage.limitReached ||
        remaining <= lowRemainingRatio;
    final canUseResetCard = usage.resetCreditsAvailable > 0 &&
        _hasActiveSubscription(profile);

    // 额度紧 + 有重置卡：多次催手动点（不会自动用）。
    if (tight && canUseResetCard) {
      final key = 'use_card:${profile.id}';
      if (_tryFire(key, cooldown: useResetCardInterval)) {
        final pct = (remaining * 100).round();
        final state = _isDepleted(current) || usage.limitReached
            ? '$label窗口已耗尽'
            : '$label窗口仅剩 $pct%';
        await _notify.show(
          title: '请手动使用重置卡 · $name',
          body: '$state；还有 ${usage.resetCreditsAvailable} 张重置卡，'
              '不会自动使用，记得去点一下',
        );
      }
      // 用尽后不再催窗口重置倒计时；将尽仍可往下走。
      if (_isDepleted(current) || usage.limitReached) return;
    } else if (_isDepleted(current) || usage.limitReached) {
      // 无卡用尽：本轮只提示一次。
      final key = 'depleted:${profile.id}:$kind:$cycleKey';
      if (_tryFire(key, cooldown: const Duration(days: 7))) {
        await _notify.show(
          title: '额度已用完 · $name',
          body: '$label窗口已耗尽，等待自动重置即可',
        );
      }
      return;
    } else if (remaining <= lowRemainingRatio) {
      final key = 'low:${profile.id}:$kind';
      if (_tryFire(key, cooldown: const Duration(hours: 2))) {
        await _notify.show(
          title: '额度将尽 · $name',
          body: '$label窗口仅剩 ${(remaining * 100).round()}%',
        );
      }
    }

    // 即将重置：只对「还有可用量」的窗口催，避免 7 天用完还刷重置提醒。
    if (!_hasUsableQuota(current)) return;

    final untilReset = _timeUntilReset(current);
    if (untilReset == null || untilReset.isNegative) return;

    final lead = _resetLeadForWindow(current);
    final interval = _countdownInterval(untilReset, lead: lead);
    if (interval == null) return;

    final key = 'reset_soon:${profile.id}:$kind:$cycleKey';
    if (_tryFire(key, cooldown: interval)) {
      await _notify.show(
        title: '窗口即将重置 · $name',
        body: '$label窗口约 ${_formatLeft(untilReset)} 后重置，'
            '剩余 ${(remaining * 100).round()}%，抓紧用掉',
      );
    }
  }

  Future<void> _checkSubscription(
    AccountProfile profile,
    UsageInfo usage,
  ) async {
    final until =
        profile.cachedSubscriptionUntil ?? profile.identity.subscriptionUntil;
    if (until == null) return;
    final left = until.toUtc().difference(DateTime.now().toUtc());
    final name = profile.name;
    final plan = profile.displayPlan;

    if (left.isNegative) {
      final key = 'sub_expired:${profile.id}:${until.toIso8601String()}';
      if (_tryFire(key, cooldown: const Duration(hours: 12))) {
        await _notify.show(
          title: '订阅已到期 · $name',
          body: '套餐 $plan 已过期，请检查续订',
        );
      }
      return;
    }

    // 用量已经见底：催订阅到期意义不大，跳过。
    if (!_accountHasUsableQuota(usage)) return;

    final interval = _countdownInterval(left, lead: expireLead);
    if (interval == null) return;
    final key = 'sub_soon:${profile.id}:${until.toIso8601String()}';
    if (_tryFire(key, cooldown: interval)) {
      await _notify.show(
        title: '订阅快到期 · $name',
        body: '套餐 $plan 约 ${_formatLeft(left)} 后到期，'
            '账号还有可用额度，建议用完或续订',
      );
    }
  }

  Future<void> _checkResetCredits(
    AccountProfile profile,
    UsageInfo current,
  ) async {
    if (!_hasActiveSubscription(profile)) return;
    if (current.resetCreditsAvailable <= 0) return;

    final expires = current.earliestResetCreditExpiry;
    if (expires == null) return;

    final left = expires.difference(DateTime.now().toUtc());
    if (left.isNegative) return;

    final needsReset = _quotaIsTight(current);
    // 卡快过期：有订阅才催；额度紧时加密提醒，防止忘点。
    final interval = needsReset
        ? _creditUrgentInterval(left)
        : _countdownInterval(left, lead: expireLead);
    if (interval == null) return;

    final key = 'credit_soon:${profile.id}:${expires.toIso8601String()}';
    if (_tryFire(key, cooldown: interval)) {
      await _notify.show(
        title: '重置卡快过期 · ${profile.name}',
        body: '还有 ${current.resetCreditsAvailable} 张重置卡，'
            '最早约 ${_formatLeft(left)} 后失效；'
            '${needsReset ? '额度已紧，请尽快手动使用' : '到期前记得手动用掉'}',
      );
    }
  }

  bool _hasActiveSubscription(AccountProfile profile) {
    final until =
        profile.cachedSubscriptionUntil ?? profile.identity.subscriptionUntil;
    if (until == null) return false;
    return until.toUtc().isAfter(DateTime.now().toUtc());
  }

  bool _quotaIsTight(UsageInfo usage) {
    if (usage.limitReached) return true;
    if (_isDepleted(usage.primary) || _isDepleted(usage.secondary)) {
      return true;
    }
    if (usage.primary != null &&
        remainingRatioOf(usage.primary) <= lowRemainingRatio) {
      return true;
    }
    if (usage.secondary != null &&
        remainingRatioOf(usage.secondary) <= lowRemainingRatio) {
      return true;
    }
    return false;
  }

  /// 额度紧时重置卡到期提醒更密，避免忘点。
  Duration? _creditUrgentInterval(Duration left) {
    if (left.isNegative) return null;
    // 仍按提前 6 小时进入提醒窗，但间隔更短。
    if (left > expireLead) return null;
    if (left > const Duration(hours: 2)) return const Duration(minutes: 45);
    return const Duration(minutes: 20);
  }

  bool _accountHasUsableQuota(UsageInfo usage) {
    if (usage.limitReached) return false;
    final windows = [usage.primary, usage.secondary].whereType<UsageWindow>();
    if (windows.isEmpty) return false;
    // 任一窗口还有可用量即可；两窗同时卡死才算没量。
    // 但若次要窗口用尽、主窗口仍满：整体仍有量 → 仍催订阅。
    // 用户例子：7 天用完 + 5 小时 100% → 仍有量，不该催「7 天到期/重置」；
    // 订阅快到期则仍应催（因为 5 小时还能用）。
    return windows.any(_hasUsableQuota);
  }

  bool _hasUsableQuota(UsageWindow window) =>
      remainingRatioOf(window) > usableRemainingRatio;

  bool _isDepleted(UsageWindow? window) {
    if (window == null) return false;
    return remainingRatioOf(window) <= depletedRemainingRatio;
  }

  Duration _resetLeadForWindow(UsageWindow window) {
    final span = Duration(seconds: window.limitWindowSeconds);
    if (span <= const Duration(hours: 6)) return shortWindowResetLead;
    return expireLead;
  }

  Duration? _countdownInterval(Duration left, {required Duration lead}) {
    if (left.isNegative || left > lead) return null;
    if (left > const Duration(hours: 2)) return const Duration(hours: 1);
    return const Duration(minutes: 30);
  }

  bool _didReset(UsageWindow? previous, UsageWindow? current) {
    if (previous == null || current == null) return false;
    if (previous.usedPercent - current.usedPercent >= 20) return true;
    final prevAt = previous.resetAt;
    final nextAt = current.resetAt;
    if (prevAt != null && nextAt != null) {
      if (nextAt.isAfter(prevAt.add(const Duration(minutes: 20)))) {
        return true;
      }
    }
    return false;
  }

  Duration? _timeUntilReset(UsageWindow window) {
    if (window.resetAt != null) {
      return window.resetAt!.difference(DateTime.now().toUtc());
    }
    if (window.resetAfterSeconds != null) {
      return Duration(seconds: window.resetAfterSeconds!);
    }
    return null;
  }

  String _formatLeft(Duration d) {
    if (d.inDays >= 1) {
      final days = d.inDays;
      final hours = d.inHours.remainder(24);
      return hours > 0 ? '$days 天 $hours 小时' : '$days 天';
    }
    if (d.inHours >= 1) {
      final hours = d.inHours;
      final mins = d.inMinutes.remainder(60);
      return mins > 0 ? '$hours 小时 $mins 分' : '$hours 小时';
    }
    return '${d.inMinutes.clamp(0, 999)} 分钟';
  }

  bool _tryFire(String key, {required Duration cooldown}) {
    final last = _lastFired[key];
    final now = DateTime.now();
    if (last != null && now.difference(last) < cooldown) return false;
    _lastFired[key] = now;
    return true;
  }
}
