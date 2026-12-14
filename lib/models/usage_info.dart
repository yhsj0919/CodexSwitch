/// 联网用量摘要（来自 chatgpt.com/backend-api/wham/usage）。
class UsageInfo {
  const UsageInfo({
    required this.raw,
    this.email,
    this.planType,
    this.primary,
    this.secondary,
    this.resetCreditsAvailable = 0,
    this.resetCredits = const [],
    this.creditsBalance,
    this.allowed = true,
    this.limitReached = false,
  });

  final Map<String, dynamic> raw;
  final String? email;
  final String? planType;
  final UsageWindow? primary;
  final UsageWindow? secondary;
  final int resetCreditsAvailable;
  final List<ResetCredit> resetCredits;
  final String? creditsBalance;
  final bool allowed;
  final bool limitReached;

  /// 可用重置卡中最早到期时间。
  DateTime? get earliestResetCreditExpiry {
    DateTime? earliest;
    for (final credit in resetCredits) {
      if (credit.status != 'available' || credit.expiresAt == null) continue;
      if (earliest == null || credit.expiresAt!.isBefore(earliest)) {
        earliest = credit.expiresAt;
      }
    }
    return earliest;
  }

  factory UsageInfo.fromJson(Map<String, dynamic> json) {
    final rateLimit = (json['rate_limit'] as Map?)?.cast<String, dynamic>();
    final resetCredits =
        (json['rate_limit_reset_credits'] as Map?)?.cast<String, dynamic>();
    final credits = (json['credits'] as Map?)?.cast<String, dynamic>();
    final detailed = (json['_reset_credits_detail'] as List?)
            ?.whereType<Map>()
            .map((e) => ResetCredit.fromJson(e.cast<String, dynamic>()))
            .toList() ??
        const <ResetCredit>[];

    return UsageInfo(
      raw: json,
      email: json['email'] as String?,
      planType: json['plan_type'] as String?,
      primary: UsageWindow.tryParse(
        (rateLimit?['primary_window'] as Map?)?.cast<String, dynamic>(),
      ),
      secondary: UsageWindow.tryParse(
        (rateLimit?['secondary_window'] as Map?)?.cast<String, dynamic>(),
      ),
      resetCreditsAvailable:
          (resetCredits?['available_count'] as num?)?.toInt() ??
              (resetCredits?['applicable_available_count'] as num?)?.toInt() ??
              detailed.where((e) => e.status == 'available').length,
      resetCredits: detailed,
      creditsBalance: credits?['balance']?.toString(),
      allowed: rateLimit?['allowed'] as bool? ?? true,
      limitReached: rateLimit?['limit_reached'] as bool? ?? false,
    );
  }

  UsageInfo withResetCredits(List<ResetCredit> credits) {
    final available = credits.where((e) => e.status == 'available').toList();
    final nextRaw = Map<String, dynamic>.from(raw)
      ..['_reset_credits_detail'] = available.map((e) => e.toJson()).toList();
    return UsageInfo(
      raw: nextRaw,
      email: email,
      planType: planType,
      primary: primary,
      secondary: secondary,
      resetCreditsAvailable:
          available.isNotEmpty ? available.length : resetCreditsAvailable,
      resetCredits: available,
      creditsBalance: creditsBalance,
      allowed: allowed,
      limitReached: limitReached,
    );
  }
}

class ResetCredit {
  const ResetCredit({
    required this.id,
    required this.status,
    this.expiresAt,
    this.title,
  });

  final String id;
  final String status;
  final DateTime? expiresAt;
  final String? title;

  factory ResetCredit.fromJson(Map<String, dynamic> json) {
    return ResetCredit(
      id: json['id']?.toString() ?? '',
      status: json['status']?.toString() ?? 'unknown',
      expiresAt: DateTime.tryParse(json['expires_at']?.toString() ?? '')?.toUtc(),
      title: json['title']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'status': status,
        if (expiresAt != null) 'expires_at': expiresAt!.toIso8601String(),
        if (title != null) 'title': title,
      };
}

class UsageWindow {
  const UsageWindow({
    required this.usedPercent,
    required this.limitWindowSeconds,
    this.resetAfterSeconds,
    this.resetAt,
  });

  final double usedPercent;
  final int limitWindowSeconds;
  final int? resetAfterSeconds;
  final DateTime? resetAt;

  String get label {
    if (limitWindowSeconds <= 0) return '用量窗口';
    if (limitWindowSeconds <= 3600) {
      return '${(limitWindowSeconds / 60).round()} 分钟';
    }
    if (limitWindowSeconds <= 86400) {
      final hours = (limitWindowSeconds / 3600).round();
      return '$hours 小时';
    }
    final days = (limitWindowSeconds / 86400).round();
    return '$days 天';
  }

  double get remainingPercent => (100 - usedPercent).clamp(0, 100);

  static UsageWindow? tryParse(Map<String, dynamic>? json) {
    if (json == null) return null;
    final used = (json['used_percent'] as num?)?.toDouble();
    final window = (json['limit_window_seconds'] as num?)?.toInt();
    if (used == null || window == null) return null;
    final resetAtSec = (json['reset_at'] as num?)?.toInt();
    return UsageWindow(
      usedPercent: used.clamp(0, 999).toDouble(),
      limitWindowSeconds: window,
      resetAfterSeconds: (json['reset_after_seconds'] as num?)?.toInt(),
      resetAt: resetAtSec == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(resetAtSec * 1000, isUtc: true),
    );
  }
}
