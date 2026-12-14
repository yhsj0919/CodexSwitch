import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lemon_ui/lemon_ui.dart';

import '../models/auth_payload.dart';
import '../models/usage_info.dart';
import '../state/account_controller.dart';
import 'formatters.dart';
import 'widgets/account_detail_panel.dart';
import 'widgets/account_list_item.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.controller,
  });

  final AccountController controller;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  AccountController get c => widget.controller;
  String? _selectedId;

  @override
  void initState() {
    super.initState();
    c.addListener(_onChanged);
    c.init();
  }

  @override
  void dispose() {
    c.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    _ensureSelection();
    if (mounted) setState(() {});
  }

  void _ensureSelection() {
    if (c.accounts.isEmpty) {
      _selectedId = null;
      return;
    }
    final exists = c.accounts.any((e) => e.id == _selectedId);
    if (!exists) {
      final active = c.accounts.where(c.isActive).firstOrNull;
      _selectedId = active?.id ?? c.accounts.first.id;
    }
  }

  AccountProfile? get _selected {
    if (_selectedId == null) return null;
    for (final account in c.accounts) {
      if (account.id == _selectedId) return account;
    }
    return null;
  }

  Future<void> _toast(String message) async {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  UsageInfo? _usageOf(AccountProfile profile) {
    final raw = profile.lastUsage;
    if (raw == null) return null;
    return UsageInfo.fromJson(raw);
  }

  AccountProfile? _findSame(AuthPayload auth) {
    final fp = auth.identity.fingerprint;
    for (final profile in c.accounts) {
      if (profile.identity.fingerprint == fp) return profile;
    }
    return null;
  }

  Future<String?> _askName({
    required String title,
    required String message,
    required String initialName,
    required String confirmLabel,
  }) async {
    final nameController = TextEditingController(text: initialName);
    final ok = await showHyperDialog<bool>(
      context: context,
      builder: (context) => HyperDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message),
            const SizedBox(height: 12),
            TextField(
              controller: nameController,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '显示名称',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          HyperButton.text(
            onPressed: () => Navigator.pop(context, false),
            label: const Text('取消'),
          ),
          HyperButton.filled(
            onPressed: () => Navigator.pop(context, true),
            label: Text(confirmLabel),
          ),
        ],
      ),
    );
    if (ok != true) return null;
    return nameController.text.trim();
  }

  Future<void> _saveAuth(AuthPayload auth, {String? preferredName}) async {
    final existing = _findSame(auth);
    final identity = auth.identity;
    final name = await _askName(
      title: existing == null ? '添加账号' : '更新账号',
      message: existing == null
          ? '将添加 ${identity.email ?? identity.fingerprint}\n'
              '套餐：${identity.planType ?? "未知"}'
          : '与「${existing.name}」是同一账号，将覆盖本地凭证。\n'
              '邮箱：${identity.email ?? "—"}\n'
              '套餐：${identity.planType ?? "未知"}',
      initialName: (preferredName != null && preferredName.isNotEmpty)
          ? preferredName
          : (existing?.name ??
              identity.email?.split('@').first ??
              identity.planType ??
              'account'),
      confirmLabel: existing == null ? '添加' : '更新',
    );
    if (name == null) return;
    if (name.isEmpty) {
      await _toast('名称不能为空');
      return;
    }
    final profile = await c.commitImport(auth: auth, name: name);
    setState(() => _selectedId = profile.id);
    await _toast(c.statusMessage ?? '完成');
  }

  Future<void> _importCurrent() async {
    try {
      final preview = await c.previewImportCurrent();
      if (!mounted) return;
      final identity = preview.auth.identity;
      final title = preview.alreadySaved ? '更新已收录账号？' : '导入当前登录？';
      final body = preview.alreadySaved
          ? '当前磁盘登录与「${preview.existing!.name}」是同一账号'
              '（${identity.email ?? identity.fingerprint}）。\n'
              '是否用最新凭证覆盖本地记录？'
          : '发现新账号：${identity.email ?? identity.fingerprint}\n'
              '套餐：${identity.planType ?? "未知"}\n'
              '是否添加到账号列表？';

      final name = await _askName(
        title: title,
        message: body,
        initialName: preview.suggestedName,
        confirmLabel: preview.alreadySaved ? '更新' : '导入',
      );
      if (name == null || name.isEmpty) return;
      final profile = await c.commitImport(auth: preview.auth, name: name);
      setState(() => _selectedId = profile.id);
      await _toast(c.statusMessage ?? '完成');
    } catch (e) {
      await _toast('$e');
    }
  }

  Future<void> _importFromFile() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['json'],
      dialogTitle: '选择 auth.json',
    );
    if (files.isEmpty) return;
    final path = files.single.path;
    if (path == null) {
      await _toast('无法读取所选文件路径');
      return;
    }
    try {
      final auth = await c.parseFile(path);
      await _saveAuth(auth);
    } catch (e) {
      await _toast('解析失败：$e');
    }
  }

  Future<void> _importFromPaste() async {
    final textController = TextEditingController();
    final nameController = TextEditingController();
    final ok = await showHyperDialog<bool>(
      context: context,
      builder: (context) => HyperDialog(
        title: const Text('粘贴 auth.json'),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                decoration: const InputDecoration(
                  labelText: '显示名称（可空，下一步确认）',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: textController,
                maxLines: 12,
                decoration: const InputDecoration(
                  labelText: 'JSON 内容',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          HyperButton.text(
            onPressed: () => Navigator.pop(context, false),
            label: const Text('取消'),
          ),
          HyperButton.filled(
            onPressed: () => Navigator.pop(context, true),
            label: const Text('继续'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final auth = await c.parseText(textController.text);
      await _saveAuth(
        auth,
        preferredName: nameController.text.trim().isEmpty
            ? null
            : nameController.text.trim(),
      );
    } catch (e) {
      await _toast('解析失败：$e');
    }
  }

  Future<void> _showAddMenu() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: HyperTheme.of(context).colors.surface,
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: HyperListGroup(
              title: const HyperText(
                '添加账号',
                variant: HyperTextVariant.sectionTitle,
              ),
              titlePosition: HyperCardTitlePosition.inside,
              children: [
                HyperListTile(
                  leading: const HyperIcon(HyperIcons.download),
                  title: const HyperText('导入当前 Codex 登录'),
                  subtitle: const HyperText(
                    '读取 auth.json，先确认再收录',
                    tone: HyperTextTone.muted,
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _importCurrent();
                  },
                ),
                HyperListTile(
                  leading: const HyperIcon(HyperIcons.folderOpen),
                  title: const HyperText('从文件导入 auth.json'),
                  onTap: () {
                    Navigator.pop(context);
                    _importFromFile();
                  },
                ),
                HyperListTile(
                  leading: const HyperIcon(HyperIcons.clipboard),
                  title: const HyperText('粘贴 JSON'),
                  onTap: () {
                    Navigator.pop(context);
                    _importFromPaste();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _safeFileStem(String name) {
    final cleaned = name.trim().replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_');
    if (cleaned.isEmpty) return 'account';
    return cleaned.length > 40 ? cleaned.substring(0, 40) : cleaned;
  }

  Future<void> _exportAccount(AccountProfile profile) async {
    try {
      final bytes = Uint8List.fromList(
        utf8.encode(profile.auth.toJsonString()),
      );
      final uri = await FilePicker.saveFile(
        fileName: '${_safeFileStem(profile.name)}_auth.json',
        bytes: bytes,
        mimeType: 'application/json',
        dialogTitle: '导出账号「${profile.name}」',
      );
      if (uri == null) return;
      await _toast('已导出「${profile.name}」');
    } catch (e) {
      await _toast('导出失败：$e');
    }
  }

  Future<void> _shareAccount(AccountProfile profile) async {
    final ok = await showHyperDialog<bool>(
      context: context,
      builder: (context) => HyperDialog(
        title: const Text('分享到剪贴板'),
        content: const Text(
          '将复制完整 auth.json（含登录凭证）。\n'
          '请勿发到公开群聊或提交到仓库。',
        ),
        actions: [
          HyperButton.text(
            onPressed: () => Navigator.pop(context, false),
            label: const Text('取消'),
          ),
          HyperButton.filled(
            onPressed: () => Navigator.pop(context, true),
            label: const Text('复制'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await Clipboard.setData(
      ClipboardData(text: profile.auth.toJsonString()),
    );
    await _toast('已复制「${profile.name}」凭证到剪贴板');
  }

  Future<void> _copyUsageSummary(AccountProfile profile) async {
    final text = usageShareText(
      _usageOf(profile),
      error: profile.lastUsageError,
      title: profile.name,
    );
    await Clipboard.setData(ClipboardData(text: text));
    await _toast('已复制用量摘要');
  }

  Future<void> _rename(AccountProfile profile) async {
    final name = await _askName(
      title: '重命名',
      message: '修改「${profile.name}」的显示名称',
      initialName: profile.name,
      confirmLabel: '保存',
    );
    if (name == null || name.isEmpty) return;
    await c.rename(profile, name);
  }

  Future<void> _delete(AccountProfile profile) async {
    final ok = await showHyperDialog<bool>(
      context: context,
      builder: (context) => HyperDialog(
        title: const Text('删除账号'),
        content: Text('从本工具删除「${profile.name}」？不会退出 Codex 当前登录。'),
        actions: [
          HyperButton.text(
            onPressed: () => Navigator.pop(context, false),
            label: const Text('取消'),
          ),
          HyperButton.filled(
            onPressed: () => Navigator.pop(context, true),
            label: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) await c.remove(profile);
  }

  Future<void> _switch(AccountProfile profile) async {
    final ok = await showHyperDialog<bool>(
      context: context,
      builder: (context) => HyperDialog(
        title: const Text('切换账号'),
        content: Text(
          '将把 Codex 当前登录替换为「${profile.name}」。\n'
          '原 auth.json 会备份到 codex_switch/previous-auth.json。\n'
          '切换后请重启 Codex。',
        ),
        actions: [
          HyperButton.text(
            onPressed: () => Navigator.pop(context, false),
            label: const Text('取消'),
          ),
          HyperButton.filled(
            onPressed: () => Navigator.pop(context, true),
            label: const Text('切换'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await c.switchTo(profile);
    await _toast(c.statusMessage ?? '已切换');
  }

  Widget _statusBar(HyperThemeData theme) {
    return ColoredBox(
      color: theme.colors.surfaceMuted,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            HyperText(
              'CODEX_HOME：${c.codexHome}',
              variant: HyperTextVariant.caption,
              tone: HyperTextTone.muted,
            ),
            if (c.statusMessage != null)
              HyperText(
                c.statusMessage!,
                variant: HyperTextVariant.caption,
                style: TextStyle(color: theme.colors.primary),
              ),
            if (c.errorMessage != null)
              HyperText(
                c.errorMessage!,
                variant: HyperTextVariant.caption,
                style: TextStyle(color: theme.colors.error),
              ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState(HyperThemeData theme) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: HyperResult.empty(
          title: '还没有收录账号',
          description: '先导入当前 Codex 登录，或添加多个 auth.json，'
              '即可联网监控各自用量与重置卡，并一键切换。',
          illustration: HyperIcon(
            HyperIcons.userRound,
            size: 56,
            color: theme.colors.textTertiary,
          ),
          actions: [
            HyperButton.filled(
              onPressed: _importCurrent,
              icon: const HyperIcon(HyperIcons.download),
              label: const Text('导入当前登录'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _splitBody(HyperThemeData theme) {
    final selected = _selected;
    const listGap = 8.0;
    const listPadH = 12.0;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 280,
          child: ColoredBox(
            color: theme.colors.surfaceMuted,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(listPadH, 12, listPadH, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const HyperText(
                        '账号列表',
                        variant: HyperTextVariant.subsectionTitle,
                      ),
                      const SizedBox(height: 4),
                      HyperText(
                        '共 ${c.accounts.length} 个',
                        variant: HyperTextVariant.caption,
                        tone: HyperTextTone.muted,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: c.accounts.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: 16),
                            child: HyperText(
                              '还没有账号，点下方添加',
                              variant: HyperTextVariant.caption,
                              tone: HyperTextTone.muted,
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(
                            listPadH,
                            8,
                            listPadH,
                            12,
                          ),
                          itemCount: c.accounts.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: listGap),
                          itemBuilder: (context, index) {
                            final profile = c.accounts[index];
                            return AccountListItem(
                              profile: profile,
                              selected: profile.id == _selectedId,
                              activeLogin: c.isActive(profile),
                              usage: _usageOf(profile),
                              onTap: () =>
                                  setState(() => _selectedId = profile.id),
                            );
                          },
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(listPadH, 8, listPadH, 12),
                  child: HyperButton.filled(
                    onPressed: c.loading ? null : _showAddMenu,
                    icon: const HyperIcon(HyperIcons.plus),
                    label: const Text('添加账号'),
                  ),
                ),
              ],
            ),
          ),
        ),
        ColoredBox(
          color: theme.colors.outline,
          child: const SizedBox(width: 1),
        ),
        Expanded(
          child: selected == null
              ? (c.accounts.isEmpty
                  ? _emptyState(theme)
                  : const Center(
                      child: HyperText(
                        '选择左侧账号查看详情',
                        variant: HyperTextVariant.bodyLarge,
                        tone: HyperTextTone.muted,
                      ),
                    ))
              : AccountDetailPanel(
                  profile: selected,
                  activeLogin: c.isActive(selected),
                  usage: _usageOf(selected),
                  onSwitch: () => _switch(selected),
                  onRefresh: () async {
                    await c.refreshOne(selected);
                    await _toast(c.statusMessage ?? '完成');
                  },
                  onExport: () => _exportAccount(selected),
                  onShare: () => _shareAccount(selected),
                  onCopyUsage: () => _copyUsageSummary(selected),
                  onRename: () => _rename(selected),
                  onDelete: () => _delete(selected),
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = HyperTheme.of(context);

    return HyperScaffold(
      appBar: HyperAppBar(
        title: const Text('Codex Switch'),
        actions: [
          HyperIconButton.ghost(
            tooltip: '同步当前登录标记',
            onPressed: c.loading
                ? null
                : () async {
                    await c.syncFromDisk();
                    await _toast(c.statusMessage ?? '已同步');
                  },
            icon: const HyperIcon(HyperIcons.link),
          ),
          HyperIconButton.ghost(
            tooltip: '刷新全部用量',
            onPressed: c.loading || c.refreshing || c.accounts.isEmpty
                ? null
                : () async {
                    await c.refreshAll();
                    await _toast(c.statusMessage ?? '完成');
                  },
            icon: c.refreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: HyperProgress.circular(size: 18),
                  )
                : const HyperIcon(HyperIcons.refreshCw),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: c.loading
          ? const Center(child: HyperProgress.circular())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _statusBar(theme),
                Expanded(child: _splitBody(theme)),
              ],
            ),
    );
  }
}
