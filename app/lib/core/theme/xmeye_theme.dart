import 'package:material_ui/material_ui.dart';

/// Paleta de cores extraída de `res/values/colors.xml` do XMEye Pro 1.5.1(G).
abstract final class XmeyeColors {
  /// `app_theme_color` / `theme` (#5A92FC)
  static const Color primary = Color(0xFF5A92FC);

  /// `theme_color_pressed` (#3660EE)
  static const Color primaryPressed = Color(0xFF3660EE);

  /// `default_bg_color` (#F0EEEF)
  static const Color background = Color(0xFFF0EEEF);

  /// `wnd_bg` (#444444) - Fundo das células da grade de vídeo
  static const Color videoCellBg = Color(0xFF444444);

  /// `video_bg` (#1A1C20) - Fundo do container do monitor
  static const Color monitorDarkBg = Color(0xFF1A1C20);

  /// `online_color` (#33ACFF) - Indicador online e borda de canal selecionado
  static const Color onlineBlue = Color(0xFF33ACFF);

  /// `green_online` (#6FD26B)
  static const Color onlineGreen = Color(0xFF6FD26B);

  /// `record_red` (#FE5353)
  static const Color recordRed = Color(0xFFFE5353);

  /// Cores da linha do tempo e tipos de gravação (compatível com RecordInfo.color_type)
  static const Color recordRegular = Color(0xFF2196F3); // Azul/Ciano: Contínuo
  static const Color recordMotion = Color(0xFFFF9800); // Âmbar/Laranja: Movimento
  static const Color recordAlarm = Color(0xFFF44336); // Vermelho: Alarme
  static const Color recordManual = Color(0xFF9C27B0); // Roxo: Manual

  /// `title_bg` (#FFFFFF)
  static const Color titleBarBg = Color(0xFFFFFFFF);

  /// `title_text_color` (#141414)
  static const Color textPrimary = Color(0xFF141414);

  /// `sub_text_color` (#777777)
  static const Color textSecondary = Color(0xFF777777);

  /// `line_color` (#E3E3E5)
  static const Color divider = Color(0xFFE3E3E5);
}

/// Tema visual fiel ao XMEye Pro (Modo Local).
abstract final class XmeyeTheme {
  static ThemeData get lightTheme {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: XmeyeColors.primary,
      primary: XmeyeColors.primary,
      secondary: XmeyeColors.onlineBlue,
      surface: Colors.white,
      error: XmeyeColors.recordRed,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: XmeyeColors.background,
      appBarTheme: const AppBarTheme(
        backgroundColor: XmeyeColors.titleBarBg,
        foregroundColor: XmeyeColors.textPrimary,
        elevation: 0.5,
        centerTitle: true,
        titleTextStyle: TextStyle(
          color: XmeyeColors.textPrimary,
          fontSize: 17,
          fontWeight: FontWeight.w600,
        ),
      ),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0.5,
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: XmeyeColors.divider, width: 0.8),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: XmeyeColors.primary,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
      dividerColor: XmeyeColors.divider,
    );
  }
}

