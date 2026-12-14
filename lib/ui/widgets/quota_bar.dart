import 'package:flutter/material.dart';
import 'package:lemon_ui/lemon_ui.dart';

/// 可用额度进度：亮色=可用，浅轨=已用。
class QuotaBar extends StatelessWidget {
  const QuotaBar({
    super.key,
    required this.remainingRatio,
    this.height = 8,
  });

  final double remainingRatio;
  final double height;

  static Color availableColor(BuildContext context, double remainingRatio) {
    final colors = HyperTheme.of(context).colors;
    if (remainingRatio <= 0.1) return colors.error;
    if (remainingRatio <= 0.3) return colors.warning;
    return colors.success;
  }

  @override
  Widget build(BuildContext context) {
    final remaining = remainingRatio.clamp(0.0, 1.0);
    final colors = HyperTheme.of(context).colors;
    return HyperProgress.linear(
      value: remaining,
      color: availableColor(context, remaining),
      trackColor: colors.outline.withValues(alpha: 0.45),
      thickness: height,
      radius: height / 2,
    );
  }
}
