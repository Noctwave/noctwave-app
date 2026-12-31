import 'package:material_ui/material_ui.dart';

/// Палитры Noctwave: OLED Dark (ТЗ 3.1) и Light — под тему системы.
///
/// Цвета поверхностей/текста переключаются темой; акцент и сигнальные
/// цвета (СТОП, индиго→коралл) общие для обеих вариаций.
abstract final class NoctwavePalette {
  // ── OLED Dark (по умолчанию, ТЗ 3.1) ────────────────────────────────
  static const Color background = Color(0xFF100D18);
  static const Color surface = Color(0xFF1E192A);
  static const Color outline = Color(0xFF373044);
  static const Color textPrimary = Color(0xFFFFF9FF);
  static const Color textSecondary = Color(0xFFBFB5CF);

  // ── Light (под светлую тему системы) ────────────────────────────────
  static const Color lightBackground = Color(0xFFF7F4FC);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightOutline = Color(0xFFE6DFEF);
  static const Color lightTextPrimary = Color(0xFF221930);
  static const Color lightTextSecondary = Color(0xFF695E76);

  // ── Общие сигнальные цвета ──────────────────────────────────────────
  /// Спокойный индиго — низкая мощность.
  static const Color accentLow = Color(0xFF6366F1);

  /// Кораллово-красный — пиковая интенсивность.
  static const Color accentHigh = Color(0xFFF43F5E);

  /// Приглушённый красный кнопки СТОП.
  static const Color stop = Color(0xFFC52A48);

  /// Истинный чёрный OLED-замка (ТЗ 3.2.4) — всегда чёрный.
  static const Color oledBlack = Color(0xFF000000);

  /// Динамический акцент: интерполяция от выбранного акцента к кораллу.
  static Color accentForIntensity(double u, {Color? from}) =>
      Color.lerp(from ?? accentLow, accentHigh, u.clamp(0.0, 1.0))!;
}

/// Набор цветов текущей вариации темы.
class NoctwaveColors {
  const NoctwaveColors({
    required this.background,
    required this.surface,
    required this.outline,
    required this.textPrimary,
    required this.textSecondary,
    required this.brightness,
  });

  final Color background;
  final Color surface;
  final Color outline;
  final Color textPrimary;
  final Color textSecondary;
  final Brightness brightness;

  bool get isDark => brightness == Brightness.dark;

  static const NoctwaveColors dark = NoctwaveColors(
    background: NoctwavePalette.background,
    surface: NoctwavePalette.surface,
    outline: NoctwavePalette.outline,
    textPrimary: NoctwavePalette.textPrimary,
    textSecondary: NoctwavePalette.textSecondary,
    brightness: Brightness.dark,
  );

  static const NoctwaveColors light = NoctwaveColors(
    background: NoctwavePalette.lightBackground,
    surface: NoctwavePalette.lightSurface,
    outline: NoctwavePalette.lightOutline,
    textPrimary: NoctwavePalette.lightTextPrimary,
    textSecondary: NoctwavePalette.lightTextSecondary,
    brightness: Brightness.light,
  );

  /// ThemeExtension для доступа к цветам из виджетов.
  static NoctwaveColors of(BuildContext context) {
    final ext = Theme.of(context).extension<NoctwaveThemeExtension>();
    if (ext != null) return ext.colors;
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }
}

class NoctwaveThemeExtension extends ThemeExtension<NoctwaveThemeExtension> {
  const NoctwaveThemeExtension(this.colors);

  final NoctwaveColors colors;

  @override
  NoctwaveThemeExtension copyWith({NoctwaveColors? colors}) =>
      NoctwaveThemeExtension(colors ?? this.colors);

  @override
  NoctwaveThemeExtension lerp(
    covariant NoctwaveThemeExtension? other,
    double t,
  ) {
    if (other == null) return this;
    return t < 0.5 ? this : other;
  }
}

/// Строит тему для заданной вариации и акцентного цвета.
ThemeData buildNoctwaveTheme({
  NoctwaveColors colors = NoctwaveColors.dark,
  Color accent = NoctwavePalette.accentLow,
}) {
  final onAccent = accent.computeLuminance() > .179
      ? Colors.black
      : Colors.white;
  final tint = Color.alphaBlend(
    accent.withValues(alpha: colors.isDark ? .25 : .13),
    colors.surface,
  );
  final ink = Color.lerp(
    accent,
    colors.textPrimary,
    colors.isDark ? .62 : .56,
  )!;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: accent,
        brightness: colors.brightness,
      ).copyWith(
        primary: accent,
        onPrimary: onAccent,
        primaryContainer: tint,
        onPrimaryContainer: ink,
        secondary: accent,
        onSecondary: onAccent,
        secondaryContainer: tint,
        onSecondaryContainer: ink,
        tertiary: colors.isDark
            ? const Color(0xFFFF94BE)
            : const Color(0xFFAF3068),
        surface: colors.surface,
        surfaceContainerLow: colors.surface,
        surfaceContainer: colors.surface,
        onSurface: colors.textPrimary,
        onSurfaceVariant: colors.textSecondary,
        outline: colors.textSecondary,
        outlineVariant: colors.outline,
        error: colors.isDark ? const Color(0xFFFF98A7) : NoctwavePalette.stop,
        onError: colors.isDark ? Colors.black : Colors.white,
      );
  final field = OutlineInputBorder(
    borderRadius: BorderRadius.circular(18),
    borderSide: BorderSide(color: colors.outline),
  );

  return ThemeData(
    useMaterial3: true,
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        ...const PageTransitionsTheme().builders,
        TargetPlatform.iOS: const _WideBackTransition(),
      },
    ),
    brightness: colors.brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: colors.background,
    canvasColor: colors.background,
    dividerColor: colors.outline,
    extensions: <ThemeExtension<dynamic>>[NoctwaveThemeExtension(colors)],
    appBarTheme: AppBarTheme(
      backgroundColor: colors.background,
      foregroundColor: colors.textPrimary,
      elevation: 0,
      centerTitle: false,
      scrolledUnderElevation: 0,
      titleSpacing: 20,
      titleTextStyle: TextStyle(
        color: colors.textPrimary,
        fontSize: 21,
        letterSpacing: -.55,
        fontWeight: FontWeight.w700,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: ink),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: colors.surface,
      labelStyle: TextStyle(color: colors.textSecondary),
      floatingLabelStyle: TextStyle(color: ink),
      border: field,
      enabledBorder: field,
      focusedBorder: field.copyWith(
        borderSide: BorderSide(color: ink, width: 1.5),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    cardTheme: CardThemeData(
      color: colors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: colors.outline),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surface,
      height: 70,
      elevation: 0,
      indicatorColor: tint,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 12,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: selected ? ink : colors.textSecondary,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? ink
              : colors.textSecondary,
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: colors.surface,
      selectedColor: tint,
      checkmarkColor: ink,
      side: BorderSide(color: colors.outline),
      labelStyle: TextStyle(color: colors.textPrimary),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return accent.withValues(alpha: 0.25);
          }
          return colors.surface;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return accent;
          return colors.textPrimary;
        }),
        side: WidgetStateProperty.all(BorderSide(color: colors.outline)),
        shape: WidgetStateProperty.all(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: onAccent,
        minimumSize: const Size(48, 50),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: colors.textPrimary,
        side: BorderSide(color: colors.outline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      ),
    ),
    textTheme: TextTheme(
      headlineMedium: TextStyle(
        color: colors.textPrimary,
        fontSize: 30,
        fontWeight: FontWeight.w800,
        letterSpacing: -1,
      ),
      titleLarge: TextStyle(
        color: colors.textPrimary,
        fontWeight: FontWeight.w700,
        letterSpacing: -.45,
      ),
      headlineSmall: TextStyle(
        color: colors.textPrimary,
        fontWeight: FontWeight.w700,
      ),
      titleMedium: TextStyle(
        color: colors.textPrimary,
        fontWeight: FontWeight.w600,
      ),
      bodyMedium: TextStyle(color: colors.textPrimary),
      bodySmall: TextStyle(color: colors.textSecondary),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      backgroundColor: colors.isDark ? colors.surface : colors.textPrimary,
      contentTextStyle: TextStyle(
        color: colors.isDark ? colors.textPrimary : colors.surface,
      ),
    ),
  );
}

// Cupertino reads the leading safe inset for its drag area. Restore the
// actual insets inside the page so layout and keyboard handling stay intact.
class _WideBackTransition extends PageTransitionsBuilder {
  static final _ios =
      const PageTransitionsTheme().builders[TargetPlatform.iOS]!;
  @override
  Duration get transitionDuration => _ios.transitionDuration;
  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      _ios.delegatedTransition;
  const _WideBackTransition();
  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final mq = MediaQuery.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final padding = mq.padding.copyWith(
      left: rtl ? null : mq.padding.left.clamp(64.0, double.infinity),
      right: rtl ? mq.padding.right.clamp(64.0, double.infinity) : null,
    );
    return MediaQuery(
      data: mq.copyWith(padding: padding),
      child: _ios.buildTransitions(
        route,
        context,
        animation,
        secondaryAnimation,
        MediaQuery(data: mq, child: child),
      ),
    );
  }
}
