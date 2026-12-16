import '../models/auth_payload.dart';

/// 只把轮换后的凭证写回发起刷新的那一个账号。
///
/// 同一个 Team 工作区里的其他席位即使持有过同一枚旧 refresh_token，
/// 也不能跟着改。OpenAI 会把后一次刷新当成另一次登录，把另一个席位作废。
List<AccountProfile> applyRotatedRefresh({
  required List<AccountProfile> accounts,
  required String originId,
  required AuthPayload refreshed,
}) {
  return [
    for (final profile in accounts)
      if (profile.id == originId)
        profile.copyWith(
          auth: refreshed,
          updatedAt: DateTime.now().toUtc(),
          clearUsageError: true,
        )
      else
        profile,
  ];
}
