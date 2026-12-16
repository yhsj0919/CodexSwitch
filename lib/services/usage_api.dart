import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/account_identity.dart';
import '../models/auth_payload.dart';
import '../models/usage_info.dart';

class UsageApiException implements Exception {
  UsageApiException(this.message, {this.statusCode, this.refreshedAuth});
  final String message;
  final int? statusCode;

  /// 用量查询失败前已经轮换成功的凭证。调用方必须落盘，不能退回旧 refresh_token。
  final AuthPayload? refreshedAuth;

  @override
  String toString() => message;
}

class _MintedTokens {
  const _MintedTokens({
    required this.accessToken,
    this.idToken,
    this.refreshToken,
  });

  final String accessToken;
  final String? idToken;
  final String? refreshToken;
}

/// ChatGPT Codex 用量 / 重置卡查询。
class UsageApi {
  UsageApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _usageUrl =
      'https://chatgpt.com/backend-api/wham/usage';
  static const _resetCreditsUrl =
      'https://chatgpt.com/backend-api/wham/rate-limit-reset-credits';
  static const _tokenUrl = 'https://auth.openai.com/oauth/token';
  static const _defaultClientId = 'app_EMoamEEZ73f0CkXaXp7hrann';

  Future<({UsageInfo usage, AuthPayload? refreshedAuth})> fetchUsage(
    AuthPayload auth, {
    Future<void> Function(AuthPayload refreshed)? onRefreshed,
  }) async {
    var working = auth;
    var didRefresh = false;

    Future<void> publish(AuthPayload next) async {
      didRefresh = true;
      working = next;
      await onRefreshed?.call(next);
    }

    UsageApiException withRefresh(UsageApiException error) {
      if (!didRefresh) return error;
      return UsageApiException(
        error.message,
        statusCode: error.statusCode,
        refreshedAuth: working,
      );
    }

    // 即将过期时先主动续期，避免无操作时 access_token 悄悄失效。
    if (working.needsTokenRefresh()) {
      try {
        working = await refreshTokens(working);
        didRefresh = true;
      } catch (_) {
        // 预刷新失败仍继续用旧 token 试一次，由下方 401 路径兜底。
      }
      if (didRefresh) await onRefreshed?.call(working);
    }
    try {
      final usage = await _getUsage(working);
      return (
        usage: usage,
        refreshedAuth: didRefresh ? working : null,
      );
    } on UsageApiException catch (e) {
      if (didRefresh || (e.statusCode != 401 && e.statusCode != 403)) {
        throw withRefresh(e);
      }
      await publish(await refreshTokens(working));
      try {
        final usage = await _getUsage(working);
        return (usage: usage, refreshedAuth: working);
      } on UsageApiException catch (retryError) {
        throw withRefresh(retryError);
      }
    }
  }

  /// 仅在需要时续期；未续期返回 null。
  Future<AuthPayload?> ensureFreshTokens(AuthPayload auth) async {
    if (!auth.needsTokenRefresh()) return null;
    return refreshTokens(auth);
  }

  Future<UsageInfo> _getUsage(AuthPayload auth) async {
    final headers = _authHeaders(auth);
    final response = await _client
        .get(Uri.parse(_usageUrl), headers: headers)
        .timeout(const Duration(seconds: 25));

    if (response.statusCode >= 200 && response.statusCode < 300) {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        throw UsageApiException('用量响应格式无效');
      }
      var usage = UsageInfo.fromJson(decoded.cast<String, dynamic>());
      try {
        final credits = await _getResetCredits(headers);
        if (credits.isNotEmpty) {
          usage = usage.withResetCredits(credits);
        }
      } catch (_) {
        // 重置卡详情失败不影响主用量。
      }
      return usage;
    }

    throw UsageApiException(
      '用量查询失败 (${response.statusCode})',
      statusCode: response.statusCode,
    );
  }

  Map<String, String> _authHeaders(AuthPayload auth) {
    final access = auth.accessToken;
    if (access == null || access.isEmpty) {
      throw UsageApiException('缺少 access_token，无法查询用量');
    }
    // 请求头要和这枚 access_token 里的工作区声明一致。
    // 档案里的 account_id 若和 token 不一致，继续用档案值会 401。
    final accountId = AccountIdentity.accountIdFromJwt(access) ??
        auth.identity.accountId ??
        auth.accountId;
    final headers = <String, String>{
      'Authorization': 'Bearer $access',
      'User-Agent': 'CodexSwitch/1.0',
      'Accept': 'application/json',
    };
    if (accountId != null && accountId.isNotEmpty) {
      headers['ChatGPT-Account-Id'] = accountId;
    }
    return headers;
  }

  Future<List<ResetCredit>> _getResetCredits(Map<String, String> headers) async {
    final response = await _client
        .get(Uri.parse(_resetCreditsUrl), headers: headers)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return const [];
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) return const [];
    final list = decoded['credits'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => ResetCredit.fromJson(e.cast<String, dynamic>()))
        .where((e) => e.status == 'available')
        .toList();
  }

  Future<AuthPayload> refreshTokens(AuthPayload auth) async {
    final refresh = auth.refreshToken;
    if (refresh == null || refresh.isEmpty) {
      throw UsageApiException('缺少 refresh_token，请重新登录该账号');
    }
    final provenance =
        (auth.tokens['oauth_provenance'] as Map?)?.cast<String, dynamic>();
    final clientId = provenance?['client_id'] as String? ?? _defaultClientId;
    final tokens = await _mintTokens(refresh, clientId);
    return auth.copyWithUpdatedTokens(
      accessToken: tokens.accessToken,
      idToken: tokens.idToken ?? auth.idToken,
      refreshToken: tokens.refreshToken ?? refresh,
    );
  }

  Future<_MintedTokens> _mintTokens(String refresh, String clientId) async {
    final response = await _client
        .post(
          Uri.parse(_tokenUrl),
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'User-Agent': 'CodexSwitch/1.0',
          },
          body: jsonEncode({
            'grant_type': 'refresh_token',
            'refresh_token': refresh,
            'client_id': clientId,
          }),
        )
        .timeout(const Duration(seconds: 25));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw UsageApiException(
        _refreshFailureMessage(response),
        statusCode: response.statusCode,
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw UsageApiException('刷新 token 响应无效');
    }
    final map = decoded.cast<String, dynamic>();
    final access = map['access_token'] as String?;
    if (access == null || access.isEmpty) {
      throw UsageApiException('刷新结果缺少 access_token');
    }
    final idToken = map['id_token'] as String?;
    final nextRefresh = map['refresh_token'] as String?;
    return _MintedTokens(
      accessToken: access,
      idToken: (idToken == null || idToken.isEmpty) ? null : idToken,
      refreshToken:
          (nextRefresh == null || nextRefresh.isEmpty) ? null : nextRefresh,
    );
  }

  String _refreshFailureMessage(http.Response response) {
    final code = _oauthErrorCode(response.body);
    const dead = {
      'refresh_token_reused',
      'refresh_token_invalidated',
      'refresh_token_expired',
      'invalid_grant',
    };
    if (code != null && dead.contains(code)) {
      return '刷新 token 失败 (${response.statusCode} $code)，请重新登录该账号';
    }
    if (code != null) {
      return '刷新 token 失败 (${response.statusCode} $code)';
    }
    return '刷新 token 失败 (${response.statusCode})';
  }

  String? _oauthErrorCode(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final error = decoded['error'];
      if (error is String && error.isNotEmpty && error.length < 80) {
        return error;
      }
      if (error is Map) {
        final code = error['code'] ?? error['type'];
        if (code is String && code.isNotEmpty && code.length < 80) {
          return code;
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  void dispose() => _client.close();
}
