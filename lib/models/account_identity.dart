import 'dart:convert';

import 'auth_payload.dart';

/// 从 JWT / auth.json 解析出的账号身份与订阅摘要。
class AccountIdentity {
  const AccountIdentity({
    this.email,
    this.name,
    this.userId,
    this.accountId,
    this.planType,
    this.subscriptionStart,
    this.subscriptionUntil,
  });

  final String? email;
  final String? name;
  final String? userId;
  final String? accountId;
  final String? planType;
  final DateTime? subscriptionStart;
  final DateTime? subscriptionUntil;

  /// 用于判断“是否已收录同一账号”。
  ///
  /// Team 下多个成员共享同一个 [accountId]（工作区），必须优先用 [userId]
  /// 区分；同一用户挂在不同工作区时再用 accountId 拆开。
  String get fingerprint {
    final uid = userId?.trim();
    final aid = accountId?.trim();
    final hasUser = uid != null && uid.isNotEmpty;
    final hasAcct = aid != null && aid.isNotEmpty;
    if (hasUser && hasAcct) {
      return 'user:$uid|acct:$aid';
    }
    if (hasUser) {
      return 'user:$uid';
    }
    if (email != null && email!.isNotEmpty) {
      return 'email:${email!.toLowerCase()}';
    }
    if (hasAcct) {
      return 'acct:$aid';
    }
    return 'unknown';
  }

  bool get isIdentifiable => fingerprint != 'unknown';

  factory AccountIdentity.fromAuth(AuthPayload auth) {
    final idClaims = _decodeJwtClaims(auth.idToken);
    final accessClaims = _decodeJwtClaims(auth.accessToken);
    final idAuth = _openaiAuthClaim(idClaims);
    final accessAuth = _openaiAuthClaim(accessClaims);

    DateTime? parseTs(dynamic value) {
      if (value == null) return null;
      if (value is num) {
        return DateTime.fromMillisecondsSinceEpoch(
          value.toInt() * 1000,
          isUtc: true,
        );
      }
      return DateTime.tryParse(value.toString());
    }

    return AccountIdentity(
      email: idClaims?['email'] as String? ??
          accessClaims?['email'] as String?,
      name: idClaims?['name'] as String?,
      userId: idAuth?['user_id'] as String? ??
          idAuth?['chatgpt_user_id'] as String? ??
          accessAuth?['user_id'] as String? ??
          accessAuth?['chatgpt_user_id'] as String? ??
          idClaims?['sub'] as String? ??
          accessClaims?['sub'] as String?,
      accountId: auth.accountId ??
          idAuth?['chatgpt_account_id'] as String? ??
          accessAuth?['chatgpt_account_id'] as String?,
      planType: idAuth?['chatgpt_plan_type'] as String? ??
          accessAuth?['chatgpt_plan_type'] as String?,
      subscriptionStart:
          parseTs(idAuth?['chatgpt_subscription_active_start']),
      subscriptionUntil:
          parseTs(idAuth?['chatgpt_subscription_active_until']),
    );
  }

  static Map<String, dynamic>? _decodeJwtClaims(String? jwt) {
    if (jwt == null || jwt.isEmpty) return null;
    final parts = jwt.split('.');
    if (parts.length < 2) return null;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final decoded = utf8.decode(base64Url.decode(normalized));
      final json = jsonDecode(decoded);
      if (json is Map<String, dynamic>) return json;
      if (json is Map) return json.cast<String, dynamic>();
    } catch (_) {
      return null;
    }
    return null;
  }

  static Map<String, dynamic>? _openaiAuthClaim(Map<String, dynamic>? claims) {
    final raw = claims?['https://api.openai.com/auth'];
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return raw.cast<String, dynamic>();
    return null;
  }
}
