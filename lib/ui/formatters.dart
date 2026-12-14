import '../models/usage_info.dart';

String formatLocal(DateTime? utc) {
  if (utc == null) return '—';
  final local = utc.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}

double remainingRatioOf(UsageWindow? window) {
  if (window == null) return 0;
  return (1.0 - window.usedPercent.clamp(0, 100) / 100.0).clamp(0.0, 1.0);
}

String formatCountdown(UsageWindow window) {
  if (window.resetAt != null) {
    final diff = window.resetAt!.difference(DateTime.now().toUtc());
    if (diff.isNegative) return '已到期/可重置';
    return _humanDuration(diff);
  }
  if (window.resetAfterSeconds != null) {
    return _humanDuration(Duration(seconds: window.resetAfterSeconds!));
  }
  return '—';
}

/// 友好窗口名：`5小时剩余` / `本周剩余`。
String windowRemainingLabel(UsageWindow window) {
  final seconds = window.limitWindowSeconds;
  if (seconds <= 0) return '剩余';
  if (seconds <= 3600) return '${(seconds / 60).round()}分钟剩余';
  if (seconds <= 86400) return '${(seconds / 3600).round()}小时剩余';
  final days = (seconds / 86400).round();
  if (days == 7) return '本周剩余';
  return '$days天剩余';
}

/// 重置时间括号：`(12-14 21:24重置)`；未开始用量时常无 reset_at。
String formatResetParen(UsageWindow window) {
  final at = window.resetAt;
  if (at != null) {
    final local = at.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return ' (${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}重置)';
  }
  if (window.resetAfterSeconds != null) {
    return ' (${_humanDuration(Duration(seconds: window.resetAfterSeconds!))}后重置)';
  }
  // 额度几乎没用过时，接口经常不给重置时刻。
  if (remainingRatioOf(window) >= 0.995) return ' (未开始)';
  return '';
}

/// 单窗口一行：`5小时剩余 100% (12-14 21:24重置)`
String trayWindowLine(UsageWindow window) {
  final pct = (remainingRatioOf(window) * 100).round();
  return '${windowRemainingLabel(window)} $pct%${formatResetParen(window)}';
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

/// 重置时刻最近的用量窗口（5 小时 / 本周等因账号而异，只取一个）。
/// 优先选有明确重置时间的窗口；都没有时再退回任意窗口。
UsageWindow? nearestResetWindow(UsageInfo? usage) {
  if (usage == null) return null;
  final candidates =
      [usage.primary, usage.secondary].whereType<UsageWindow>().toList();
  if (candidates.isEmpty) return null;

  UsageWindow? bestWithEta;
  Duration? bestEta;
  UsageWindow? fallback;
  for (final window in candidates) {
    fallback ??= window;
    final eta = _timeUntilReset(window);
    if (eta == null) continue;
    if (bestEta == null || eta < bestEta) {
      bestWithEta = window;
      bestEta = eta;
    }
  }
  return bestWithEta ?? fallback;
}

/// 托盘/摘要：只展示最近重置的那一个窗口。
List<String> trayWindowLines(UsageInfo? usage, {String? error}) {
  if (usage == null) {
    return [error != null ? '用量获取失败' : '用量未拉取'];
  }
  final nearest = nearestResetWindow(usage);
  if (nearest == null) return ['无窗口数据'];
  return [trayWindowLine(nearest)];
}

/// 可分享的用量纯文本（仍列出全部窗口，便于复制完整信息）。
String usageShareText(UsageInfo? usage, {String? error, String? title}) {
  final lines = <String>[];
  if (usage == null) {
    lines.add(error != null ? '用量获取失败' : '用量未拉取');
  } else {
    if (usage.primary != null) lines.add(trayWindowLine(usage.primary!));
    if (usage.secondary != null) lines.add(trayWindowLine(usage.secondary!));
    if (lines.isEmpty) lines.add('无窗口数据');
  }
  final body = lines.join('\n');
  if (title == null || title.isEmpty) return body;
  return '$title\n$body';
}

/// 托盘 tip 短摘要：只显示最近重置窗口（含重置时间 / 未开始）。
String trayUsageSummary(UsageInfo? usage, {String? error}) {
  if (usage == null) {
    return error != null ? '用量获取失败' : '用量未拉取';
  }
  final nearest = nearestResetWindow(usage);
  if (nearest == null) return '无窗口数据';
  return trayWindowLine(nearest);
}

String _humanDuration(Duration d) {
  final hours = d.inHours;
  final minutes = d.inMinutes.remainder(60);
  if (hours >= 48) {
    final days = hours ~/ 24;
    final remH = hours.remainder(24);
    return '$days 天 $remH 小时';
  }
  if (hours > 0) return '$hours 小时 $minutes 分';
  return '$minutes 分';
}

String maskEmail(String? email) {
  if (email == null || email.isEmpty) return '未知邮箱';
  final at = email.indexOf('@');
  if (at <= 1) return email;
  final name = email.substring(0, at);
  final domain = email.substring(at);
  if (name.length <= 2) return '${name[0]}*$domain';
  return '${name[0]}***${name[name.length - 1]}$domain';
}
