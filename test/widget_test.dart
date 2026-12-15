import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:codex_switch/models/account_identity.dart';
import 'package:codex_switch/models/auth_payload.dart';
import 'package:codex_switch/models/usage_info.dart';

void main() {
  test('AuthPayload parses tokens and identity fields', () {
    final auth = AuthPayload.fromJson({
      'auth_mode': 'chatgpt',
      'OPENAI_API_KEY': null,
      'tokens': {
        'id_token': _fakeJwt({
          'email': 'a@example.com',
          'sub': 'user-1',
          'https://api.openai.com/auth': {
            'user_id': 'user-1',
            'chatgpt_account_id': 'acct-1',
            'chatgpt_plan_type': 'plus',
            'chatgpt_subscription_active_until': '2026-12-31T00:00:00Z',
          },
        }),
        'access_token': _fakeJwt({
          'https://api.openai.com/auth': {
            'user_id': 'user-1',
            'chatgpt_account_id': 'acct-1',
            'chatgpt_plan_type': 'plus',
          },
        }),
        'refresh_token': 'refresh',
        'account_id': 'acct-1',
      },
      'last_refresh': '2026-12-01T00:00:00Z',
    });

    expect(auth.accountId, 'acct-1');
    expect(auth.identity.email, 'a@example.com');
    expect(auth.identity.userId, 'user-1');
    expect(auth.identity.planType, 'plus');
    expect(auth.identity.fingerprint, 'user:user-1|acct:acct-1');
  });

  test('UsageInfo parses windows and reset credits', () {
    final usage = UsageInfo.fromJson({
      'plan_type': 'team',
      'email': 'a@example.com',
      'rate_limit': {
        'allowed': true,
        'limit_reached': false,
        'primary_window': {
          'used_percent': 12,
          'limit_window_seconds': 18000,
          'reset_after_seconds': 1000,
          'reset_at': 1797251765,
        },
        'secondary_window': {
          'used_percent': 80,
          'limit_window_seconds': 604800,
          'reset_after_seconds': 400000,
          'reset_at': 1797663840,
        },
      },
      'rate_limit_reset_credits': {'available_count': 2},
    });

    expect(usage.planType, 'team');
    expect(usage.primary?.usedPercent, 12);
    expect(usage.secondary?.label, '7 天');
    expect(usage.resetCreditsAvailable, 2);
  });

  test('AccountIdentity fingerprints distinguish team members', () {
    const a = AccountIdentity(
      userId: 'u1',
      accountId: 'team-1',
      email: 'a@b.c',
    );
    const b = AccountIdentity(
      userId: 'u2',
      accountId: 'team-1',
      email: 'other@b.c',
    );
    expect(a.fingerprint, isNot(b.fingerprint));
    expect(a.fingerprint, 'user:u1|acct:team-1');
    expect(b.fingerprint, 'user:u2|acct:team-1');
  });

  test('AccountIdentity fingerprints keep same user+workspace together', () {
    const a = AccountIdentity(userId: 'u1', accountId: 'team-1', email: 'a@b.c');
    const b = AccountIdentity(
      userId: 'u1',
      accountId: 'team-1',
      email: 'other@b.c',
    );
    expect(a.fingerprint, b.fingerprint);
  });

  test('AccountIdentity fingerprints split same user across workspaces', () {
    const personal = AccountIdentity(userId: 'u1', accountId: 'personal');
    const team = AccountIdentity(userId: 'u1', accountId: 'team-1');
    expect(personal.fingerprint, isNot(team.fingerprint));
  });
}

String _fakeJwt(Map<String, Object?> claims) {
  final header = base64Url.encode(utf8.encode('{"alg":"none"}'));
  final payload = base64Url.encode(utf8.encode(jsonEncode(claims)));
  return '$header.$payload.sig';
}
