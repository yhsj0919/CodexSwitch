import 'package:flutter/material.dart';
import 'package:lemon_ui/lemon_ui.dart';

import '../../models/auth_payload.dart';
import '../../models/usage_info.dart';
import '../formatters.dart';
import 'quota_bar.dart' show QuotaBar;

/// 左侧账号卡片：识别信息 + 用量预览（详情不再重复这些摘要）。
class AccountListItem extends StatelessWidget {
  const AccountListItem({
    super.key,
    required this.profile,
    required this.selected,
    required this.activeLogin,
    required this.usage,
    required this.onTap,
  });

  final AccountProfile profile;
  final bool selected;
  final bool activeLogin;
  final UsageInfo? usage;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = HyperTheme.of(context);
    final primaryRemain = remainingRatioOf(usage?.primary);
    final secondaryRemain = remainingRatioOf(usage?.secondary);

    final card = HyperTitledCard(
      titlePosition: HyperCardTitlePosition.inside,
      style: const HyperTitledCardStyle(
        titlePadding: EdgeInsets.fromLTRB(12, 10, 12, 0),
        titleSpacing: 6,
      ),
      title: Row(
        children: [
          Expanded(
            child: HyperText(
              profile.name,
              variant: HyperTextVariant.subsectionTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (activeLogin) ...[
            const SizedBox(width: 6),
            const HyperTag.info(
              label: '当前',
              variant: HyperTagVariant.emphasized,
            ),
          ],
        ],
      ),
      cardStyle: HyperCardStyle(
        margin: EdgeInsets.zero,
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        background: HyperFill.color(
          selected ? theme.colors.primaryContainer : theme.colors.surface,
        ),
        border: selected
            ? Border.all(color: theme.colors.primary.withValues(alpha: 0.45))
            : Border.all(color: theme.colors.outline.withValues(alpha: 0.8)),
        material: const HyperSurfaceMaterial.solid(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HyperText(
            maskEmail(profile.displayEmail),
            variant: HyperTextVariant.caption,
            tone: HyperTextTone.muted,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
          if (usage == null)
            HyperText(
              profile.lastUsageError != null ? '用量获取失败' : '未拉取用量',
              variant: HyperTextVariant.label,
              style: TextStyle(
                color: profile.lastUsageError != null
                    ? theme.colors.error
                    : theme.colors.textTertiary,
              ),
            )
          else ...[
            if (usage!.primary != null) ...[
              _MiniQuota(
                label: usage!.primary!.label,
                remaining: primaryRemain,
              ),
              if (usage!.secondary != null) const SizedBox(height: 8),
            ],
            if (usage!.secondary != null)
              _MiniQuota(
                label: usage!.secondary!.label,
                remaining: secondaryRemain,
              ),
          ],
        ],
      ),
    );

    return HyperPressable(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      builder: (context, states, child) {
        final pressed = states.contains(HyperControlState.pressed);
        return Transform.scale(
          scale: pressed ? 0.985 : 1,
          child: child,
        );
      },
      child: card,
    );
  }
}

class _MiniQuota extends StatelessWidget {
  const _MiniQuota({required this.label, required this.remaining});

  final String label;
  final double remaining;

  @override
  Widget build(BuildContext context) {
    final pct = (remaining * 100).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            HyperText(
              label,
              variant: HyperTextVariant.label,
              tone: HyperTextTone.muted,
            ),
            const Spacer(),
            HyperText(
              '$pct%',
              variant: HyperTextVariant.label,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: QuotaBar.availableColor(context, remaining),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        QuotaBar(remainingRatio: remaining, height: 6),
      ],
    );
  }
}
