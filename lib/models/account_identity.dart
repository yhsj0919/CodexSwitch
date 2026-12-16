import 'dart:convert';

import 'auth_payload.dart';

/// 从 JWT / auth.json 解析出的账号身份与订阅摘要。
class AccountIdentity {
  const AccountIdentity({
    this.email,
    this.name,
    this.userId,
    this.accountUserId,
    this.accountId,
    this.planType,
    this.subscriptionStart,
    this.subscriptionUntil,
  });

  final String? email;
  final String? name;
  final String? userId;

  /// 工作区席位 id（`chatgpt_account_user_id`）。同一 Team 的成员共享
  /// [accountId]，但席位 id 各不相同。
  final String? accountUserId;
  final String? accountId;
  final String? planType;
  final DateTime? subscriptionStart;
  final DateTime? subscriptionUntil;

  /// 用于判断“是否已收录同一账号”。
  ///
  /// 同一个 Team 的子账号共享 [accountId]，但人不是同一个。
  /// 席位、用户、邮箱有一项不同，就视为另一个账户，不能互相覆盖。
  String get fingerprint {
    final parts = <String>[];
    void add(String key, String? value) {
      final text = value?.trim();
      if (text != null && text.isNotEmpty) parts.add('$key:$text');
    }

    add('seat', accountUserId);
    add('user', userId);
    add('acct', accountId);
    final mail = email?.trim().toLowerCase();
    if (mail != null && mail.isNotEmpty) parts.add('email:$mail');
    if (parts.isEmpty) return 'unknown';
    return parts.join('|');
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
      accountUserId: idAuth?['chatgpt_account_user_id'] as String? ??
          accessAuth?['chatgpt_account_user_id'] as String?,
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

  /// access_token 里的工作区 id。请求头必须和这枚 token 自己的声明一致。
  static String? accountIdFromJwt(String? jwt) {
    final id = _openaiAuthClaim(_decodeJwtClaims(jwt))?['chatgpt_account_id'];
    if (id is String && id.trim().isNotEmpty) return id.trim();
    return null;
  }

  static Map<String, dynamic>? _openaiAuthClaim(Map<String, dynamic>? claims) {
    final raw = claims?['https://api.openai.com/auth'];
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return raw.cast<String, dynamic>();
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) return decoded.cast<String, dynamic>();
      } catch (_) {
        return null;
      }
    }
    return null;
  }
}
