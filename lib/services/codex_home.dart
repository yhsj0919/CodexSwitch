import 'dart:io';

import 'package:path/path.dart' as p;

/// 解析 Codex 主目录与 auth.json 路径。
class CodexHome {
  CodexHome._();

  static String resolve() {
    final fromEnv = Platform.environment['CODEX_HOME'];
    if (fromEnv != null && fromEnv.trim().isNotEmpty) {
      return fromEnv.trim();
    }
    final home = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        Directory.current.path;
    return p.join(home, '.codex');
  }

  static String get authPath => p.join(resolve(), 'auth.json');

  static String get previousAuthPath =>
      p.join(resolve(), 'codex_switch', 'previous-auth.json');

  static Directory get switchDir =>
      Directory(p.join(resolve(), 'codex_switch'));

  static File get accountsFile =>
      File(p.join(switchDir.path, 'accounts.json'));
}
