import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'account_identity.dart';

/// Codex `auth.json` 完整载荷，切换账号时整文件替换。
class AuthPayload {
  AuthPayload({
    required this.raw,
    required this.authMode,
    required this.tokens,
    this.openaiApiKey,
    this.lastRefresh,
  });

  final Map<String, dynamic> raw;
  final String? authMode;
  final Map<String, dynamic> tokens;
  final String? openaiApiKey;
  final DateTime? lastRefresh;

  factory AuthPayload.fromJson(Map<String, dynamic> json) {
    final tokens = Map<String, dynamic>.from(
      (json['tokens'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
    return AuthPayload(
      raw: Map<String, dynamic>.from(json),
      authMode: json['auth_mode'] as String?,
      tokens: tokens,
      openaiApiKey: json['OPENAI_API_KEY'] as String?,
      lastRefresh: DateTime.tryParse(json['last_refresh']?.toString() ?? ''),
    );
  }

  factory AuthPayload.fromJsonString(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('auth.json 根节点必须是对象');
    }
    return AuthPayload.fromJson(decoded);
  }

  String toJsonString({bool pretty = true}) {
    if (pretty) {
      return const JsonEncoder.withIndent('  ').convert(raw);
    }
    return jsonEncode(raw);
  }

  String? get accessToken => tokens['access_token'] as String?;
  String? get refreshToken => tokens['refresh_token'] as String?;
  String? get idToken => tokens['id_token'] as String?;
  String? get accountId => tokens['account_id'] as String?;

  AccountIdentity get identity => AccountIdentity.fromAuth(this);

  /// access_token JWT 的 `exp`；解析失败时返回 null。
  DateTime? get accessTokenExpiresAt {
    final claims = _decodeJwtClaims(accessToken);
    final exp = claims?['exp'];
    if (exp is num) {
      return DateTime.fromMillisecondsSinceEpoch(
        exp.toInt() * 1000,
        isUtc: true,
      );
    }
    return null;
  }

  /// 是否已过期，或将在 [within] 内过期（默认提前 15 分钟续期）。
  ///
  /// 读不到 `exp` 时不主动刷新。导入的 Team 席位经常没有可靠的过期时间，
  /// 抢先轮换会把还有效的 refresh_token 换成新的；若这次结果没落盘，
  /// 旧 token 会在服务端失效，之后只能 401。
  bool needsTokenRefresh({
    Duration within = const Duration(minutes: 15),
  }) {
    final exp = accessTokenExpiresAt;
    if (exp == null) return false;
    return !exp.isAfter(DateTime.now().toUtc().add(within));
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

  AuthPayload copyWithUpdatedTokens({
    required String accessToken,
    String? idToken,
    String? refreshToken,
    DateTime? lastRefresh,
  }) {
    final nextTokens = Map<String, dynamic>.from(tokens)
      ..['access_token'] = accessToken;
    if (idToken != null && idToken.isNotEmpty) {
      nextTokens['id_token'] = idToken;
    }
    if (refreshToken != null && refreshToken.isNotEmpty) {
      nextTokens['refresh_token'] = refreshToken;
    }
    final nextRaw = Map<String, dynamic>.from(raw)
      ..['tokens'] = nextTokens
      ..['last_refresh'] =
          (lastRefresh ?? DateTime.now().toUtc()).toIso8601String();
    return AuthPayload.fromJson(nextRaw);
  }
}

/// 本地收录的账号档案。
class AccountProfile {
  AccountProfile({
    required this.id,
    required this.name,
    required this.auth,
    required this.createdAt,
    required this.updatedAt,
    this.cachedPlanType,
    this.cachedEmail,
    this.cachedSubscriptionUntil,
    this.lastUsage,
    this.lastUsageError,
    this.lastUsageAt,
  });

  final String id;
  final String name;
  final AuthPayload auth;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? cachedPlanType;
  final String? cachedEmail;
  final DateTime? cachedSubscriptionUntil;
  final Map<String, dynamic>? lastUsage;
  final String? lastUsageError;
  final DateTime? lastUsageAt;

  AccountIdentity get identity => auth.identity;

  String get displayEmail =>
      cachedEmail ?? identity.email ?? identity.accountId ?? '未知账号';

  String get displayPlan =>
      cachedPlanType ?? identity.planType ?? auth.authMode ?? 'unknown';

  factory AccountProfile.create({
    required String name,
    required AuthPayload auth,
  }) {
    final identity = auth.identity;
    final now = DateTime.now().toUtc();
    return AccountProfile(
      id: const Uuid().v4(),
      name: name,
      auth: auth,
      createdAt: now,
      updatedAt: now,
      cachedPlanType: identity.planType,
      cachedEmail: identity.email,
      cachedSubscriptionUntil: identity.subscriptionUntil,
    );
  }

  AccountProfile copyWith({
    String? name,
    AuthPayload? auth,
    DateTime? updatedAt,
    String? cachedPlanType,
    String? cachedEmail,
    DateTime? cachedSubscriptionUntil,
    Map<String, dynamic>? lastUsage,
    String? lastUsageError,
    DateTime? lastUsageAt,
    bool clearUsageError = false,
  }) {
    final nextAuth = auth ?? this.auth;
    final identity = nextAuth.identity;
    return AccountProfile(
      id: id,
      name: name ?? this.name,
      auth: nextAuth,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      cachedPlanType: cachedPlanType ?? identity.planType ?? this.cachedPlanType,
      cachedEmail: cachedEmail ?? identity.email ?? this.cachedEmail,
      cachedSubscriptionUntil: cachedSubscriptionUntil ??
          identity.subscriptionUntil ??
          this.cachedSubscriptionUntil,
      lastUsage: lastUsage ?? this.lastUsage,
      lastUsageError:
          clearUsageError ? null : (lastUsageError ?? this.lastUsageError),
      lastUsageAt: lastUsageAt ?? this.lastUsageAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'auth': auth.raw,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'cachedPlanType': cachedPlanType,
        'cachedEmail': cachedEmail,
        'cachedSubscriptionUntil':
            cachedSubscriptionUntil?.toIso8601String(),
        'lastUsage': lastUsage,
        'lastUsageError': lastUsageError,
        'lastUsageAt': lastUsageAt?.toIso8601String(),
      };

  factory AccountProfile.fromJson(Map<String, dynamic> json) {
    return AccountProfile(
      id: json['id'] as String? ?? const Uuid().v4(),
      name: json['name'] as String? ?? '未命名',
      auth: AuthPayload.fromJson(
        Map<String, dynamic>.from(json['auth'] as Map),
      ),
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      updatedAt: DateTime.tryParse(json['updatedAt']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      cachedPlanType: json['cachedPlanType'] as String?,
      cachedEmail: json['cachedEmail'] as String?,
      cachedSubscriptionUntil:
          DateTime.tryParse(json['cachedSubscriptionUntil']?.toString() ?? ''),
      lastUsage: (json['lastUsage'] as Map?)?.cast<String, dynamic>(),
      lastUsageError: json['lastUsageError'] as String?,
      lastUsageAt: DateTime.tryParse(json['lastUsageAt']?.toString() ?? ''),
    );
  }
}
