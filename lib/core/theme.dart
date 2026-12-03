import 'package:material_ui/material_ui.dart';

class AppColors {
  const AppColors._();

  static const Color ink = Color(0xFF5B3A86);
  static const Color inkDeep = Color(0xFF2A173E);
  static const Color paper = Color(0xFFF8F3EA);
  static const Color paperLight = Color(0xFFFFFBF4);
  static const Color paperDark = Color(0xFFEDE2D3);
  static const Color cinnabar = Color(0xFFA8465A);
  static const Color gold = Color(0xFFB4883F);
  static const Color goldDeep = Color(0xFF8A6528);
  static const Color goldBright = Color(0xFFDDBB73);
  static const Color muted = Color(0xFF746C78);
  static const Color outline = Color(0xFFDCD0BE);
  static const Color success = Color(0xFF337A5D);
  static const Color danger = Color(0xFFB4473F);

  static const Color darkBackground = Color(0xFF100B17);
  static const Color darkSurface = Color(0xFF1A1323);
  static const Color darkSurfaceHigh = Color(0xFF2A1E37);
  static const Color darkOutline = Color(0xFF453655);
  static const Color darkPrimary = Color(0xFFD5BDF1);
  static const Color darkCinnabar = Color(0xFFE3A6BA);
  static const Color darkGold = Color(0xFFE3C27C);

  static Color moduleColor(String moduleId) {
    return switch (moduleId) {
      'verbal' => const Color(0xFF6D4C99),
      'quantitative' => const Color(0xFFB77A3F),
      'judgment' => const Color(0xFF5B5B9C),
      'data' => const Color(0xFF9A7B3F),
      'general' => const Color(0xFF9A5878),
      _ => ink,
    };
  }

  static Color parseHex(String value, {Color fallback = ink}) {
    final cleaned = value.replaceFirst('#', '').trim();
    if (cleaned.length != 6) return fallback;
    final parsed = int.tryParse(cleaned, radix: 16);
    return parsed == null ? fallback : Color(0xFF000000 | parsed);
  }
}

ThemeData buildAppTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final seed = isDark ? AppColors.darkPrimary : AppColors.ink;
  final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: brightness)
      .copyWith(
        primary: isDark ? AppColors.darkPrimary : AppColors.ink,
        onPrimary: isDark ? AppColors.inkDeep : AppColors.paperLight,
        secondary: isDark ? AppColors.darkGold : AppColors.goldDeep,
        onSecondary: isDark ? AppColors.inkDeep : Colors.white,
        tertiary: isDark ? const Color(0xFFE1B6D1) : const Color(0xFF7A4A6D),
        surface: isDark ? AppColors.darkSurface : AppColors.paperLight,
        onSurface: isDark ? const Color(0xFFF3EDF7) : AppColors.inkDeep,
        outline: isDark ? AppColors.darkOutline : AppColors.outline,
        outlineVariant: isDark
            ? const Color(0xFF372A44)
            : const Color(0xFFE9DDCD),
        surfaceContainerHighest: isDark
            ? AppColors.darkSurfaceHigh
            : const Color(0xFFF1E6D8),
        error: isDark ? const Color(0xFFF3A6B1) : AppColors.danger,
      );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: isDark
        ? AppColors.darkBackground
        : AppColors.paper,
    fontFamilyFallback: const [
      'Microsoft YaHei',
      'PingFang SC',
      'Noto Sans CJK SC',
      'Noto Sans SC',
    ],
    visualDensity: VisualDensity.standard,
    splashFactory: InkSparkle.splashFactory,
  );

  final textTheme = base.textTheme
      .copyWith(
        displayLarge: base.textTheme.displayLarge?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -1.5,
          height: 1.1,
        ),
        displayMedium: base.textTheme.displayMedium?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -1.2,
          height: 1.15,
        ),
        headlineLarge: base.textTheme.headlineLarge?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.6,
          height: 1.25,
        ),
        headlineMedium: base.textTheme.headlineMedium?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
          height: 1.3,
        ),
        titleLarge: base.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
          height: 1.4,
        ),
        titleMedium: base.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          height: 1.45,
        ),
        bodyLarge: base.textTheme.bodyLarge?.copyWith(
          height: 1.7,
          letterSpacing: 0.05,
        ),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(
          height: 1.65,
          letterSpacing: 0.05,
        ),
        labelLarge: base.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      )
      .apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface);

  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: scheme.outlineVariant),
  );

  return base.copyWith(
    textTheme: textTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: textTheme.titleLarge,
      iconTheme: IconThemeData(color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(
      color: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 1,
      space: 1,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: textTheme.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        side: BorderSide(color: scheme.outline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: textTheme.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(40, 40),
        textStyle: textTheme.labelLarge,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: isDark
          ? AppColors.darkSurfaceHigh.withValues(alpha: 0.6)
          : const Color(0xFFFCF7EF),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: scheme.primary, width: 1.6),
      ),
      errorBorder: border.copyWith(borderSide: BorderSide(color: scheme.error)),
      focusedErrorBorder: border.copyWith(
        borderSide: BorderSide(color: scheme.error, width: 1.5),
      ),
      hintStyle: textTheme.bodyMedium?.copyWith(
        color: scheme.onSurface.withValues(alpha: 0.45),
      ),
      labelStyle: textTheme.bodyMedium?.copyWith(
        color: scheme.onSurface.withValues(alpha: 0.72),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      side: BorderSide(color: scheme.outlineVariant),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      labelStyle: textTheme.labelMedium,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 70,
      backgroundColor: isDark ? AppColors.darkSurface : AppColors.paperLight,
      surfaceTintColor: Colors.transparent,
      indicatorColor: (isDark ? AppColors.darkPrimary : AppColors.ink)
          .withValues(alpha: 0.13),
      labelTextStyle: WidgetStatePropertyAll(textTheme.labelSmall),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          color: selected
              ? scheme.primary
              : scheme.onSurface.withValues(alpha: 0.5),
          size: 23,
        );
      }),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: Colors.transparent,
      indicatorColor: (isDark ? AppColors.darkPrimary : AppColors.ink)
          .withValues(alpha: 0.12),
      selectedIconTheme: IconThemeData(color: scheme.primary, size: 24),
      unselectedIconTheme: IconThemeData(
        color: scheme.onSurface.withValues(alpha: 0.5),
        size: 22,
      ),
      selectedLabelTextStyle: textTheme.labelMedium?.copyWith(
        color: scheme.primary,
        fontWeight: FontWeight.w700,
      ),
      unselectedLabelTextStyle: textTheme.labelMedium?.copyWith(
        color: scheme.onSurface.withValues(alpha: 0.55),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      backgroundColor: isDark ? AppColors.darkSurfaceHigh : AppColors.inkDeep,
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: Colors.white),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.outlineVariant,
    ),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      iconColor: scheme.primary,
    ),
    extensions: const [],
  );
}

ThemeMode themeModeFromPreference(String value) => switch (value) {
  'light' => ThemeMode.light,
  'dark' => ThemeMode.dark,
  _ => ThemeMode.system,
};
