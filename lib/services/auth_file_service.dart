import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/auth_payload.dart';
import 'codex_home.dart';

class AuthFileService {
  Future<AuthPayload?> readCurrent() async {
    final file = File(CodexHome.authPath);
    if (!await file.exists()) return null;
    final text = await file.readAsString();
    if (text.trim().isEmpty) return null;
    return AuthPayload.fromJsonString(text);
  }

  Future<void> writeCurrent(AuthPayload auth) async {
    final file = File(CodexHome.authPath);
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.codex-switch.tmp');
    await tmp.writeAsString(auth.toJsonString(), flush: true);
    if (await file.exists()) {
      await file.delete();
    }
    await tmp.rename(file.path);
  }

  Future<void> backupCurrentBeforeSwitch() async {
    final current = File(CodexHome.authPath);
    if (!await current.exists()) return;
    await CodexHome.switchDir.create(recursive: true);
    final backup = File(CodexHome.previousAuthPath);
    await current.copy(backup.path);
  }

  Future<AuthPayload> parseFromPath(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      throw FileSystemException('文件不存在', path);
    }
    return AuthPayload.fromJsonString(await file.readAsString());
  }

  Future<AuthPayload> parseFromText(String text) {
    return Future.value(AuthPayload.fromJsonString(text));
  }

  /// 简单检测常见 Codex 进程（仅提示，不强制结束）。
  Future<List<String>> detectRunningCodexClients() async {
    if (!Platform.isWindows) return const [];
    try {
      final result = await Process.run(
        'tasklist',
        ['/FO', 'CSV', '/NH'],
        runInShell: true,
      );
      if (result.exitCode != 0) return const [];
      final out = result.stdout.toString().toLowerCase();
      const targets = <String, String>{
        'codex.exe': 'Codex CLI',
        'codex desktop.exe': 'Codex Desktop',
        'chatgpt.exe': 'ChatGPT Desktop',
      };
      final found = <String>[];
      for (final entry in targets.entries) {
        if (out.contains(entry.key)) {
          found.add(entry.value);
        }
      }
      return found;
    } catch (_) {
      return const [];
    }
  }

  Future<Map<String, dynamic>> exportBundle(List<Map<String, dynamic>> accounts) {
    return Future.value({
      'format': 'codex_switch.accounts',
      'version': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'accounts': accounts,
    });
  }

  String suggestNameFromAuth(AuthPayload auth) {
    final email = auth.identity.email;
    if (email != null && email.contains('@')) {
      return email.split('@').first;
    }
    final plan = auth.identity.planType;
    if (plan != null && plan.isNotEmpty) {
      return plan;
    }
    return 'account';
  }

  Future<void> ensureSwitchDir() async {
    await CodexHome.switchDir.create(recursive: true);
    final readme = File(p.join(CodexHome.switchDir.path, 'README.txt'));
    if (!await readme.exists()) {
      await readme.writeAsString(
        'CodexSwitch 本地数据目录。\n'
        'accounts.json 含明文登录凭证，请勿分享或提交到仓库。\n',
      );
    }
  }
}

class AccountsStore {
  Future<List<Map<String, dynamic>>> loadRaw() async {
    await CodexHome.switchDir.create(recursive: true);
    final file = CodexHome.accountsFile;
    if (!await file.exists()) return [];
    final text = await file.readAsString();
    if (text.trim().isEmpty) return [];
    final decoded = jsonDecode(text);
    if (decoded is List) {
      return decoded
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    }
    if (decoded is Map && decoded['accounts'] is List) {
      return (decoded['accounts'] as List)
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    }
    throw const FormatException('accounts.json 格式无效');
  }

  Future<void> saveRaw(List<Map<String, dynamic>> accounts) async {
    await CodexHome.switchDir.create(recursive: true);
    final file = CodexHome.accountsFile;
    final tmp = File('${file.path}.tmp');
    final payload = {
      'version': 1,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      'accounts': accounts,
    };
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
      flush: true,
    );
    if (await file.exists()) {
      await file.delete();
    }
    await tmp.rename(file.path);
  }
}
