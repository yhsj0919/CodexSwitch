import 'package:flutter/material.dart';
import 'package:lemon_ui/lemon_ui.dart';

import '../../models/usage_info.dart';
import '../formatters.dart';
import 'quota_bar.dart' show QuotaBar;

class UsageBars extends StatelessWidget {
  const UsageBars({super.key, required this.usage, this.error});

  final UsageInfo? usage;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = HyperTheme.of(context);
    if (error != null && usage == null) {
      return HyperText(
        error!,
        variant: HyperTextVariant.bodySmall,
        style: TextStyle(color: theme.colors.error),
      );
    }
    if (usage == null) {
      return const HyperText(
        '尚未拉取用量',
        variant: HyperTextVariant.bodySmall,
        tone: HyperTextTone.muted,
      );
    }

    final tags = <Widget>[
      if (usage!.resetCreditsAvailable > 0)
        HyperTag.neutral(label: '重置卡 ${usage!.resetCreditsAvailable}'),
      if (usage!.creditsBalance != null)
        HyperTag.info(label: 'Credits ${usage!.creditsBalance}'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!usage!.allowed || usage!.limitReached) ...[
          HyperTag.error(
            label: usage!.limitReached ? '已触达限流' : '账号当前不可用',
            variant: HyperTagVariant.emphasized,
          ),
          if (usage!.primary != null ||
              usage!.secondary != null ||
              tags.isNotEmpty)
            const SizedBox(height: 12),
        ],
        if (usage!.primary != null) _QuotaRow(window: usage!.primary!),
        if (usage!.secondary != null) ...[
          const SizedBox(height: 12),
          _QuotaRow(window: usage!.secondary!),
        ],
        if (tags.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: tags,
          ),
        ],
      ],
    );
  }
}

class _QuotaRow extends StatelessWidget {
  const _QuotaRow({required this.window});

  final UsageWindow window;

  @override
  Widget build(BuildContext context) {
    final remainingRatio = remainingRatioOf(window);
    final remainingPct = (remainingRatio * 100).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: HyperText(
                window.label,
                variant: HyperTextVariant.label,
              ),
            ),
            HyperText(
              '剩余 $remainingPct%',
              variant: HyperTextVariant.caption,
              tone: HyperTextTone.muted,
            ),
          ],
        ),
        const SizedBox(height: 6),
        QuotaBar(remainingRatio: remainingRatio, height: 10),
        const SizedBox(height: 6),
        HyperText(
          '重置倒计时 ${formatCountdown(window)}'
          '${window.resetAt != null ? ' · ${formatLocal(window.resetAt)}' : ''}',
          variant: HyperTextVariant.caption,
          tone: HyperTextTone.muted,
        ),
      ],
    );
  }
}
