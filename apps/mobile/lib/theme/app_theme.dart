import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Semantic color tokens for Smart-Track-AI ("Crisp Editorial Fintech").
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.bgCanvas,
    required this.bgSurface,
    required this.bgSubtle,
    required this.borderSubtle,
    required this.textPrimary,
    required this.textSecondary,
    required this.accentPrimary,
    required this.semanticCredit,
    required this.semanticWarning,
    required this.semanticDebit,
  });

  final Color bgCanvas;
  final Color bgSurface;
  final Color bgSubtle;
  final Color borderSubtle;
  final Color textPrimary;
  final Color textSecondary;
  final Color accentPrimary;
  final Color semanticCredit;
  final Color semanticWarning;
  final Color semanticDebit;

  /// Warm Stone Light palette.
  static const light = AppColors(
    bgCanvas: Color(0xFFF7F6F2),
    bgSurface: Color(0xFFFFFFFF),
    bgSubtle: Color(0xFFEFECE6),
    borderSubtle: Color(0xFFE4E0D8),
    textPrimary: Color(0xFF111315),
    textSecondary: Color(0xFF5C636A),
    accentPrimary: Color(0xFF2B4C7E),
    semanticCredit: Color(0xFF0F8A5F),
    semanticWarning: Color(0xFFB45309),
    semanticDebit: Color(0xFFB91C1C),
  );

  /// Obsidian Dark palette.
  static const dark = AppColors(
    bgCanvas: Color(0xFF0D0F12),
    bgSurface: Color(0xFF16191E),
    bgSubtle: Color(0xFF1E2229),
    borderSubtle: Color(0xFF262B33),
    textPrimary: Color(0xFFF2F4F7),
    textSecondary: Color(0xFF8E959E),
    accentPrimary: Color(0xFF5B8DEF),
    semanticCredit: Color(0xFF22C58B),
    semanticWarning: Color(0xFFF59E0B),
    semanticDebit: Color(0xFFF87171),
  );

  @override
  AppColors copyWith({
    Color? bgCanvas,
    Color? bgSurface,
    Color? bgSubtle,
    Color? borderSubtle,
    Color? textPrimary,
    Color? textSecondary,
    Color? accentPrimary,
    Color? semanticCredit,
    Color? semanticWarning,
    Color? semanticDebit,
  }) {
    return AppColors(
      bgCanvas: bgCanvas ?? this.bgCanvas,
      bgSurface: bgSurface ?? this.bgSurface,
      bgSubtle: bgSubtle ?? this.bgSubtle,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      accentPrimary: accentPrimary ?? this.accentPrimary,
      semanticCredit: semanticCredit ?? this.semanticCredit,
      semanticWarning: semanticWarning ?? this.semanticWarning,
      semanticDebit: semanticDebit ?? this.semanticDebit,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      bgCanvas: Color.lerp(bgCanvas, other.bgCanvas, t)!,
      bgSurface: Color.lerp(bgSurface, other.bgSurface, t)!,
      bgSubtle: Color.lerp(bgSubtle, other.bgSubtle, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      accentPrimary: Color.lerp(accentPrimary, other.accentPrimary, t)!,
      semanticCredit: Color.lerp(semanticCredit, other.semanticCredit, t)!,
      semanticWarning: Color.lerp(semanticWarning, other.semanticWarning, t)!,
      semanticDebit: Color.lerp(semanticDebit, other.semanticDebit, t)!,
    );
  }
}

/// 4px base grid spacing constants from specs/design.md.
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

/// Crisp Editorial Fintech theme builder for Warm Stone Light & Obsidian Dark.
abstract final class AppTheme {
  static ThemeData get light => _buildTheme(Brightness.light, AppColors.light);
  static ThemeData get dark => _buildTheme(Brightness.dark, AppColors.dark);

  /// Returns a JetBrains Mono text style with tabular numerals for amounts and dates.
  static TextStyle monoStyle({
    double fontSize = 14,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
  }) {
    return GoogleFonts.jetBrainsMono(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  static ThemeData _buildTheme(Brightness brightness, AppColors colors) {
    final baseTheme = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: colors.bgCanvas,
      colorScheme: ColorScheme(
        brightness: brightness,
        primary: colors.accentPrimary,
        onPrimary: Colors.white,
        secondary: colors.bgSubtle,
        onSecondary: colors.textPrimary,
        error: colors.semanticDebit,
        onError: Colors.white,
        surface: colors.bgSurface,
        onSurface: colors.textPrimary,
        outline: colors.borderSubtle,
      ),
      extensions: [colors],
    );

    final textTheme = GoogleFonts.plusJakartaSansTextTheme(baseTheme.textTheme).apply(
      bodyColor: colors.textPrimary,
      displayColor: colors.textPrimary,
    );

    return baseTheme.copyWith(
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: colors.bgCanvas,
        foregroundColor: colors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
          color: colors.textPrimary,
          letterSpacing: -0.3,
        ),
      ),
      cardTheme: CardThemeData(
        color: colors.bgSurface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: colors.borderSubtle, width: 1),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colors.borderSubtle,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.bgSubtle,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        hintStyle: textTheme.bodyMedium?.copyWith(color: colors.textSecondary),
        labelStyle: textTheme.bodyMedium?.copyWith(color: colors.textSecondary),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colors.borderSubtle, width: 1),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colors.borderSubtle, width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colors.accentPrimary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colors.semanticDebit, width: 1),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colors.semanticDebit, width: 1.5),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: colors.accentPrimary,
          foregroundColor: Colors.white,
          elevation: 0,
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: 0.1,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.textPrimary,
          side: BorderSide(color: colors.borderSubtle, width: 1),
          minimumSize: const Size.fromHeight(44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

extension AppColorsBuildContext on BuildContext {
  AppColors get appColors =>
      Theme.of(this).extension<AppColors>() ?? AppColors.light;
}
