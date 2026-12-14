import 'package:flutter/material.dart';
import 'package:lemon_ui/lemon_ui.dart';

/// Codex Switch 的 lemon_ui 主题：系统字体 + 按钮实色，避免玻璃材质/图标回退。
abstract final class AppThemes {
  static const seed = Color(0xFF0F6E56);

  static final HyperThemeData hyperLight = HyperThemeData.light(
    seedColor: seed,
    // 不传 fontFamily：走 lemon_ui 内置系统字体（Windows: Microsoft YaHei UI）
    typography: const HyperTypographyScheme.desktop(),
  ).copyWith(
    // 按钮保持实色，避免继承全局玻璃材质导致发灰/发虚
    buttonTheme: HyperButtonThemeData(
      style: HyperButtonStyle(
        material: const HyperSurfaceMaterial.solid(),
      ),
    ),
    iconButtonTheme: HyperIconButtonThemeData(
      style: HyperIconButtonStyle(
        material: const HyperSurfaceMaterial.solid(),
      ),
    ),
  );

  /// MaterialApp 兜底主题（字体与背景）；控件外观由 HyperTheme 同步。
  static ThemeData get materialLight => hyperLight
      .toMaterialThemeData(
        ThemeData(
          useMaterial3: true,
          brightness: Brightness.light,
          colorScheme: ColorScheme.fromSeed(seedColor: seed),
        ),
      )
      .copyWith(
        extensions: <ThemeExtension<dynamic>>[hyperLight],
      );
}
