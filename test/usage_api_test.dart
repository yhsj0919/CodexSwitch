import 'dart:convert';

import 'package:codex_switch/models/auth_payload.dart';
import 'package:codex_switch/services/rotated_tokens.dart';
import 'package:codex_switch/services/usage_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  test('refresh keeps id_token when the response omits it', () async {
    final client = _Script((request) async {
      expect(request.headers['content-type'], contains('application/json'));
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['grant_type'], 'refresh_token');
      expect(body['refresh_token'], 'rt-old');
      expect(body['client_id'], 'app_EMoamEEZ73f0CkXaXp7hrann');
      return http.Response(
        jsonEncode({
          'access_token': _jwt({'sub': 'user-a'}),
          'refresh_token': 'rt-new',
        }),
        200,
      );
    });
    final api = UsageApi(client: client);
    final auth = _auth(seat: 'seat-a', refresh: 'rt-old');

    final next = await api.refreshTokens(auth);

    expect(next.refreshToken, 'rt-new');
    expect(next.idToken, auth.idToken);
    expect(next.accountId, 'team-1');
    api.dispose();
  });

  test('team seats refresh separately even with the same refresh token string', () async {
    var calls = 0;
    final client = _Script((request) async {
      calls++;
      final n = calls;
      return http.Response(
        jsonEncode({
          'access_token': _jwt({'sub': 'minted-$n'}),
          'refresh_token': 'rt-new-$n',
        }),
        200,
      );
    });
    final api = UsageApi(client: client);
    final a = _auth(seat: 'seat-a', refresh: 'rt-old', accountId: 'team-a');
    final b = _auth(seat: 'seat-b', refresh: 'rt-old', accountId: 'team-b');

    final results = await Future.wait([
      api.refreshTokens(a),
      api.refreshTokens(b),
    ]);

    expect(calls, 2);
    expect(results[0].accountId, 'team-a');
    expect(results[1].accountId, 'team-b');
    expect(results[0].refreshToken, isNot(results[1].refreshToken));
    expect(results[0].idToken, a.idToken);
    expect(results[1].idToken, b.idToken);
    api.dispose();
  });

  test('usage 401 still keeps the rotated refresh token', () async {
    var usageCalls = 0;
    final client = _Script((request) async {
      if (request.method == 'GET') {
        usageCalls++;
        return http.Response('unauthorized', 401);
      }
      return http.Response(
        jsonEncode({
          'access_token': _jwt({
            'https://api.openai.com/auth': {
              'chatgpt_account_user_id': 'seat-a',
              'chatgpt_account_id': 'team-1',
            },
          }),
          'refresh_token': 'rt-new',
        }),
        200,
      );
    });
    final api = UsageApi(client: client);
    final auth = _auth(seat: 'seat-a', refresh: 'rt-old');
    AuthPayload? saved;

    await expectLater(
      api.fetchUsage(
        auth,
        onRefreshed: (next) async {
          saved = next;
        },
      ),
      throwsA(
        isA<UsageApiException>()
            .having((e) => e.statusCode, 'status', 401)
            .having((e) => e.refreshedAuth?.refreshToken, 'refresh', 'rt-new')
            .having((e) => e.refreshedAuth?.idToken, 'id', auth.idToken),
      ),
    );
    expect(usageCalls, 2);
    expect(saved?.refreshToken, 'rt-new');
    expect(saved?.accountId, 'team-1');
    api.dispose();
  });

  test('usage header follows the access token workspace', () async {
    final client = _Script((request) async {
      expect(request.headers['ChatGPT-Account-Id'], 'from-jwt');
      return http.Response(
        jsonEncode({
          'plan_type': 'team',
          'rate_limit': {'allowed': true},
        }),
        200,
      );
    });
    final api = UsageApi(client: client);
    final auth = _auth(
      seat: 'seat-a',
      refresh: 'rt-old',
      accountId: 'stored-workspace',
      jwtAccountId: 'from-jwt',
    );

    final result = await api.fetchUsage(auth);

    expect(result.usage.planType, 'team');
    expect(result.refreshedAuth, isNull);
    api.dispose();
  });

  test('refresh failure names the oauth error without echoing the token', () async {
    final client = _Script((request) async {
      return http.Response(
        jsonEncode({
          'error': {
            'code': 'refresh_token_reused',
            'message': 'already used rt-old',
          },
        }),
        401,
      );
    });
    final api = UsageApi(client: client);

    await expectLater(
      api.refreshTokens(_auth(seat: 'seat-a', refresh: 'rt-old')),
      throwsA(
        isA<UsageApiException>().having(
          (e) => e.toString(),
          'message',
          allOf(
            contains('refresh_token_reused'),
            isNot(contains('rt-old')),
          ),
        ),
      ),
    );
    api.dispose();
  });

  test('rotated refresh does not touch another team seat', () {
    final a = _profile('a', _auth(seat: 'seat-a', refresh: 'rt-old'));
    final b = _profile('b', _auth(seat: 'seat-b', refresh: 'rt-old'));
    final other = _profile('c', _auth(seat: 'seat-c', refresh: 'rt-other'));
    final refreshed = a.auth.copyWithUpdatedTokens(
      accessToken: _jwt({
        'https://api.openai.com/auth': {
          'chatgpt_account_user_id': 'seat-a',
          'chatgpt_account_id': 'team-1',
        },
      }),
      refreshToken: 'rt-new',
    );

    final next = applyRotatedRefresh(
      accounts: [a, b, other],
      originId: a.id,
      refreshed: refreshed,
    );

    expect(next[0].auth.refreshToken, 'rt-new');
    expect(next[0].auth.accessToken, refreshed.accessToken);
    expect(next[1].auth.refreshToken, b.auth.refreshToken);
    expect(next[1].auth.accessToken, b.auth.accessToken);
    expect(next[1].auth.accountId, 'team-1');
    expect(next[1].identity.fingerprint, b.identity.fingerprint);
    expect(next[2].auth.refreshToken, 'rt-other');
    expect(next[2].auth.accessToken, other.auth.accessToken);
  });
}

AuthPayload _auth({
  required String seat,
  required String refresh,
  String accountId = 'team-1',
  String? jwtAccountId,
}) {
  final workspace = jwtAccountId ?? accountId;
  final exp = DateTime.now()
          .toUtc()
          .add(const Duration(days: 2))
          .millisecondsSinceEpoch ~/
      1000;
  return AuthPayload.fromJson({
    'tokens': {
      'id_token': _jwt({
        'email': '$seat@example.com',
        'exp': exp,
        'https://api.openai.com/auth': {
          'user_id': seat,
          'chatgpt_account_user_id': seat,
          'chatgpt_account_id': workspace,
        },
      }),
      'access_token': _jwt({
        'exp': exp,
        'https://api.openai.com/auth': {
          'user_id': seat,
          'chatgpt_account_user_id': seat,
          'chatgpt_account_id': workspace,
        },
      }),
      'refresh_token': refresh,
      'account_id': accountId,
    },
  });
}

AccountProfile _profile(String id, AuthPayload auth) {
  final now = DateTime.utc(2026, 1, 1);
  return AccountProfile(
    id: id,
    name: id,
    auth: auth,
    createdAt: now,
    updatedAt: now,
  );
}

String _jwt(Map<String, Object?> claims) {
  final header = base64Url.encode(utf8.encode('{"alg":"none"}'));
  final payload = base64Url.encode(utf8.encode(jsonEncode(claims)));
  return '$header.$payload.sig';
}

class _Script extends http.BaseClient {
  _Script(this._onRequest);

  final Future<http.Response> Function(http.Request request) _onRequest;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request is! http.Request) {
      throw StateError('expected Request');
    }
    final response = await _onRequest(request);
    return http.StreamedResponse(
      Stream<List<int>>.value(response.bodyBytes),
      response.statusCode,
      headers: {
        'content-type': 'application/json',
        ...response.headers,
      },
    );
  }
}
