import 'package:flutter/material.dart';
import 'package:lemon_ui/lemon_ui.dart';

import '../formatters.dart';

/// 订阅周期进度（用于描述列表的 value 槽）：亮色=剩余；悬停显示起止时间。
class SubscriptionBar extends StatelessWidget {
  const SubscriptionBar({
    super.key,
    required this.start,
    required this.until,
    this.height = 10,
  });

  final DateTime? start;
  final DateTime? until;
  final double height;

  static Color remainingColor(BuildContext context, double remainingRatio) {
    final colors = HyperTheme.of(context).colors;
    if (remainingRatio <= 0) return colors.error;
    if (remainingRatio <= 0.15) return colors.error;
    if (remainingRatio <= 0.3) return colors.warning;
    return colors.success;
  }

  @override
  Widget build(BuildContext context) {
    final colors = HyperTheme.of(context).colors;
    if (start == null || until == null) {
      return HyperText(
        start == null && until == null
            ? '无订阅时间'
            : '开始 ${formatLocal(start)} · 到期 ${formatLocal(until)}',
        variant: HyperTextVariant.bodySmall,
        tone: HyperTextTone.muted,
      );
    }

    final now = DateTime.now().toUtc();
    final begin = start!.toUtc();
    final end = until!.toUtc();
    final totalMs = end.difference(begin).inMilliseconds;
    if (totalMs <= 0) {
      return const HyperText(
        '订阅时间无效',
        variant: HyperTextVariant.bodySmall,
        tone: HyperTextTone.muted,
      );
    }

    final remainingMs = end.difference(now).inMilliseconds;
    final remainingRatio = (remainingMs / totalMs).clamp(0.0, 1.0);
    final remainingLabel = remainingMs <= 0
        ? '已到期'
        : '剩余 ${_humanRemaining(Duration(milliseconds: remainingMs))}';

    final tooltip =
        '开始：${formatLocal(start)}\n到期：${formatLocal(until)}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        HyperText(
          remainingLabel,
          variant: HyperTextVariant.caption,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: remainingColor(context, remainingRatio),
          ),
        ),
        const SizedBox(height: 6),
        HyperTooltip(
          message: tooltip,
          waitDuration: const Duration(milliseconds: 200),
          child: MouseRegion(
            cursor: SystemMouseCursors.help,
            child: SizedBox(
              width: double.infinity,
              child: HyperProgress.linear(
                value: remainingRatio,
                color: remainingColor(context, remainingRatio),
                trackColor: colors.outline.withValues(alpha: 0.45),
                thickness: height,
                radius: height / 2,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

String _humanRemaining(Duration d) {
  final days = d.inDays;
  if (days >= 2) return '$days 天';
  final hours = d.inHours;
  if (hours >= 1) return '$hours 小时';
  final minutes = d.inMinutes;
  if (minutes >= 1) return '$minutes 分';
  return '不足 1 分';
}
