import 'package:flutter/material.dart';

/// HealthMate 老年人友好主题
///
/// 设计原则：
/// - 最小字体 16sp，正文 18sp，标题 22sp+
/// - 高对比度配色（深色文字 + 浅色背景）
/// - 大触控区域（最小 48dp，推荐 60dp）
/// - 简洁图标 + 文字标签并存
class AppTheme {
  // 主色调：温暖的蓝绿色（医疗感 + 亲切感）
  static const Color primaryColor = Color(0xFF1A7A6E);
  static const Color primaryLight = Color(0xFF4AADA0);
  static const Color primaryDark  = Color(0xFF005046);

  // 紧急色（急救卡用）
  static const Color emergencyRed = Color(0xFFD32F2F);

  // 背景
  static const Color backgroundLight = Color(0xFFF8F9FA);
  static const Color surfaceColor    = Colors.white;
  static const Color backgroundDark  = Color(0xFF0F1415);
  static const Color surfaceDark     = Color(0xFF1A2122);

  // 文字
  static const Color textPrimary        = Color(0xFF1A1A1A);
  static const Color textSecondary      = Color(0xFF555555);
  static const Color textHint           = Color(0xFF888888);
  static const Color textPrimaryDark    = Color(0xFFF1F5F9);
  static const Color textSecondaryDark  = Color(0xFFCBD5E1);
  static const Color textHintDark       = Color(0xFF94A3B8);

  // 字体大小（老年人友好）
  static const double fontSizeSmall   = 14.0;
  static const double fontSizeBase    = 18.0;  // 正文基础字号（比普通App大）
  static const double fontSizeMedium  = 20.0;
  static const double fontSizeLarge   = 24.0;
  static const double fontSizeXLarge  = 28.0;
  static const double fontSizeHuge    = 32.0;

  static ThemeData light() {
    return ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: primaryColor,
        brightness: Brightness.light,
      ),
      scaffoldBackgroundColor: backgroundLight,

      // 文字主题：整体放大
      textTheme: const TextTheme(
        bodySmall:   TextStyle(fontSize: fontSizeSmall,  color: textSecondary),
        bodyMedium:  TextStyle(fontSize: fontSizeBase,   color: textPrimary),
        bodyLarge:   TextStyle(fontSize: fontSizeMedium, color: textPrimary),
        titleSmall:  TextStyle(fontSize: fontSizeMedium, fontWeight: FontWeight.w600, color: textPrimary),
        titleMedium: TextStyle(fontSize: fontSizeLarge,  fontWeight: FontWeight.w600, color: textPrimary),
        titleLarge:  TextStyle(fontSize: fontSizeXLarge, fontWeight: FontWeight.bold, color: textPrimary),
        headlineMedium: TextStyle(fontSize: fontSizeHuge, fontWeight: FontWeight.bold, color: textPrimary),
      ),

      // 按钮：大触控区域
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(double.infinity, 60),
          textStyle: const TextStyle(fontSize: fontSizeLarge, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),

      // 输入框
      inputDecorationTheme: const InputDecorationTheme(
        contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
        ),
        labelStyle: TextStyle(fontSize: fontSizeBase),
        hintStyle:  TextStyle(fontSize: fontSizeBase, color: textHint),
      ),

      // 卡片
      cardTheme: CardThemeData(
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      ),

      // 底部导航栏：大图标+文字
      navigationBarTheme: NavigationBarThemeData(
        labelTextStyle: WidgetStateProperty.all(
          const TextStyle(fontSize: fontSizeSmall, fontWeight: FontWeight.w600),
        ),
        iconTheme: WidgetStateProperty.all(
          const IconThemeData(size: 32),
        ),
        height: 72,
      ),

      // AppBar
      appBarTheme: const AppBarTheme(
        centerTitle: true,
        titleTextStyle: TextStyle(
          fontSize: fontSizeLarge,
          fontWeight: FontWeight.bold,
          color: textPrimary,
        ),
        backgroundColor: surfaceColor,
        elevation: 0,
      ),
    );
  }

  static ThemeData dark() {
    return ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: primaryColor,
        brightness: Brightness.dark,
      ),
      scaffoldBackgroundColor: backgroundDark,

      // 文字主题：深色模式下保持高对比度与大字号
      textTheme: const TextTheme(
        bodySmall:   TextStyle(fontSize: fontSizeSmall,  color: textSecondaryDark),
        bodyMedium:  TextStyle(fontSize: fontSizeBase,   color: textPrimaryDark),
        bodyLarge:   TextStyle(fontSize: fontSizeMedium, color: textPrimaryDark),
        titleSmall:  TextStyle(fontSize: fontSizeMedium, fontWeight: FontWeight.w600, color: textPrimaryDark),
        titleMedium: TextStyle(fontSize: fontSizeLarge,  fontWeight: FontWeight.w600, color: textPrimaryDark),
        titleLarge:  TextStyle(fontSize: fontSizeXLarge, fontWeight: FontWeight.bold, color: textPrimaryDark),
        headlineMedium: TextStyle(fontSize: fontSizeHuge, fontWeight: FontWeight.bold, color: textPrimaryDark),
      ),

      // 按钮：大触控区域
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(double.infinity, 60),
          textStyle: const TextStyle(fontSize: fontSizeLarge, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),

      // 输入框
      inputDecorationTheme: const InputDecorationTheme(
        contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
        ),
        labelStyle: TextStyle(fontSize: fontSizeBase),
        hintStyle:  TextStyle(fontSize: fontSizeBase, color: textHintDark),
      ),

      // 卡片
      cardTheme: CardThemeData(
        color: surfaceDark,
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      ),

      // 底部导航栏：大图标+文字
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surfaceDark,
        labelTextStyle: WidgetStateProperty.all(
          const TextStyle(fontSize: fontSizeSmall, fontWeight: FontWeight.w600),
        ),
        iconTheme: WidgetStateProperty.all(
          const IconThemeData(size: 32),
        ),
        height: 72,
      ),

      // AppBar
      appBarTheme: const AppBarTheme(
        centerTitle: true,
        titleTextStyle: TextStyle(
          fontSize: fontSizeLarge,
          fontWeight: FontWeight.bold,
          color: textPrimaryDark,
        ),
        backgroundColor: surfaceDark,
        foregroundColor: textPrimaryDark,
        elevation: 0,
      ),
    );
  }
}

/// 主题配色偏好（默认跟随系统）
enum AppThemePreference {
  system,
  light,
  dark;

  ThemeMode get themeMode => switch (this) {
        AppThemePreference.system => ThemeMode.system,
        AppThemePreference.light => ThemeMode.light,
        AppThemePreference.dark => ThemeMode.dark,
      };
}

/// 字号偏好（用户可在设置中调整）
enum FontSizePreference {
  standard, // 默认（上面定义的尺寸）
  large,    // 放大 20%
  huge,     // 放大 40%
}
