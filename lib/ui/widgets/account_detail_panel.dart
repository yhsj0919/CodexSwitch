import 'package:flutter/material.dart';
import 'package:lemon_ui/lemon_ui.dart';

import '../../models/auth_payload.dart';
import '../../models/usage_info.dart';
import '../formatters.dart';
import 'subscription_bar.dart';
import 'usage_bars.dart';

/// 右侧账号详情：账号+订阅合并一张卡，用量单独一张。
class AccountDetailPanel extends StatelessWidget {
  const AccountDetailPanel({
    super.key,
    required this.profile,
    required this.activeLogin,
    required this.usage,
    required this.onSwitch,
    required this.onRefresh,
    required this.onExport,
    required this.onShare,
    required this.onCopyUsage,
    required this.onRename,
    required this.onDelete,
  });

  final AccountProfile profile;
  final bool activeLogin;
  final UsageInfo? usage;
  final VoidCallback onSwitch;
  final VoidCallback onRefresh;
  final VoidCallback onExport;
  final VoidCallback onShare;
  final VoidCallback onCopyUsage;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  static const _cardTitleStyle = HyperTitledCardStyle(
    titlePadding: EdgeInsets.fromLTRB(16, 14, 16, 0),
    titleSpacing: 8,
  );

  static const _cardBodyPadding = EdgeInsets.fromLTRB(16, 0, 16, 16);

  @override
  Widget build(BuildContext context) {
    final pagePad = HyperTheme.sizesOf(context).pageHorizontalPadding;
    final sectionGap = HyperTheme.sizesOf(context).compactSectionSpacing;
    final subUntil =
        profile.cachedSubscriptionUntil ?? profile.identity.subscriptionUntil;
    final subStart = profile.identity.subscriptionStart;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(pagePad, 16, pagePad, 28),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HyperTitledCard(
              titlePosition: HyperCardTitlePosition.inside,
              style: _cardTitleStyle.copyWith(
                actionPadding: const EdgeInsets.only(right: 8),
              ),
              title: HyperText(
                profile.name,
                variant: HyperTextVariant.pageTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              action: HyperMenuButton(
                variant: HyperButtonVariant.ghost,
                size: HyperButtonSizeVariant.small,
                buttonStyle: HyperButtonStyle(
                  minimumSize: const Size(32, 32),
                  minimumTapTargetSize: const Size(32, 32),
                  padding: const EdgeInsets.all(6),
                ),
                placement: HyperOverlayPlacement.bottomEnd,
                onSelected: (id) {
                  switch (id) {
                    case 'refresh':
                      onRefresh();
                    case 'export':
                      onExport();
                    case 'share':
                      onShare();
                    case 'copy_usage':
                      onCopyUsage();
                    case 'rename':
                      onRename();
                    case 'delete':
                      onDelete();
                  }
                },
                items: [
                  if (!activeLogin)
                    const HyperMenuItem(id: 'refresh', label: '刷新用量'),
                  const HyperMenuItem(id: 'export', label: '导出 auth.json'),
                  const HyperMenuItem(id: 'share', label: '分享到剪贴板'),
                  const HyperMenuItem(id: 'copy_usage', label: '复制用量摘要'),
                  const HyperMenuItem(id: 'rename', label: '重命名'),
                  const HyperMenuItem(id: 'delete', label: '删除'),
                ],
                child: const HyperIcon(HyperIcons.ellipsisVertical, size: 18),
              ),
              cardStyle: HyperCardStyle(
                margin: EdgeInsets.zero,
                material: const HyperSurfaceMaterial.solid(),
                padding: _cardBodyPadding,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      if (activeLogin) ...[
                        const HyperTag.info(
                          label: '当前登录',
                          variant: HyperTagVariant.emphasized,
                        ),
                        const SizedBox(width: 10),
                      ],
                      Flexible(
                        child: activeLogin
                            ? HyperButton.outlined(
                                onPressed: onRefresh,
                                icon: const HyperIcon(HyperIcons.refreshCw),
                                label: const Text('刷新用量'),
                              )
                            : HyperButton.tonal(
                                onPressed: onSwitch,
                                icon: const HyperIcon(HyperIcons.arrowLeftRight),
                                label: const Text('切换到此账号'),
                              ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  HyperDescriptionList(
                    style: const HyperDescriptionListStyle(
                      cellPadding: EdgeInsets.symmetric(vertical: 6),
                      labelWidth: 72,
                      labelValueSpacing: 12,
                    ),
                    items: [
                      HyperDescriptionItem(
                        id: 'email',
                        label: const Text('邮箱'),
                        value: Text(maskEmail(profile.displayEmail)),
                      ),
                      HyperDescriptionItem(
                        id: 'plan',
                        label: const Text('套餐'),
                        value: Text(profile.displayPlan),
                      ),
                      HyperDescriptionItem(
                        id: 'period',
                        label: const Text('订阅'),
                        value: SubscriptionBar(
                          start: subStart,
                          until: subUntil,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            SizedBox(height: sectionGap),
            HyperTitledCard(
              titlePosition: HyperCardTitlePosition.inside,
              style: _cardTitleStyle,
              title: const HyperText(
                '用量监控',
                variant: HyperTextVariant.sectionTitle,
              ),
              cardStyle: HyperCardStyle(
                margin: EdgeInsets.zero,
                material: const HyperSurfaceMaterial.solid(),
                padding: _cardBodyPadding,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  UsageBars(
                    usage: usage,
                    error: profile.lastUsageError,
                  ),
                  if (profile.lastUsageAt != null) ...[
                    const SizedBox(height: 12),
                    HyperText(
                      '更新于 ${formatLocal(profile.lastUsageAt)}',
                      variant: HyperTextVariant.caption,
                      tone: HyperTextTone.muted,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
