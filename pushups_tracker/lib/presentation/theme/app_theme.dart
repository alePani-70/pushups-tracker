import 'package:flutter/material.dart';

/// "Aurora" theme (design/round1/aurora/tokens.json): deep-ink navy surfaces
/// lit by ONE violet → cyan → mint gradient that only marks what moves you
/// forward (primary action, next-up card edge, progress). Everything else is
/// calm, hairline-bordered and large-radius.
///
/// Colour roles outside [ColorScheme] live in [AppColors].
class AppColors extends ThemeExtension<AppColors> {
  final Color accent;
  final Color success;
  final Color successContainer;
  final Color warning;

  /// Violet → cyan → mint ramp (see [gradientStops]).
  final List<Color> gradient;
  static const List<double> gradientStops = [0.0, 0.55, 1.0];

  /// Foreground on top of [gradient] (buttons, pills).
  final Color onGradient;

  /// 1 px card border.
  final Color hairline;

  /// Tint for walk segments in the run timeline (jog uses the primary colour).
  final Color walkSegment;

  const AppColors({
    required this.accent,
    required this.success,
    required this.successContainer,
    required this.warning,
    required this.gradient,
    required this.onGradient,
    required this.hairline,
    required this.walkSegment,
  });

  static const dark = AppColors(
    accent: Color(0xFFA996FF),
    success: Color(0xFF4FE0A0),
    successContainer: Color(0xFF0E3B2C),
    warning: Color(0xFFFFB86B),
    gradient: [Color(0xFF8B6CFF), Color(0xFF3CC8F5), Color(0xFF6AF0C8)],
    onGradient: Color(0xFF07111C),
    hairline: Color(0x13FFFFFF),
    walkSegment: Color(0x29A996FF),
  );

  static const light = AppColors(
    accent: Color(0xFF5B3FD6),
    success: Color(0xFF12805A),
    successContainer: Color(0xFFD2F4E4),
    warning: Color(0xFFB25E00),
    gradient: [Color(0xFF5B3FD6), Color(0xFF0A7598), Color(0xFF087F66)],
    onGradient: Color(0xFFFFFFFF),
    hairline: Color(0x140F1623),
    walkSegment: Color(0x1A5B3FD6),
  );

  static AppColors of(BuildContext context) => Theme.of(context).extension<AppColors>()!;

  LinearGradient get linearGradient => LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: gradient,
        stops: gradientStops,
      );

  @override
  AppColors copyWith({
    Color? accent,
    Color? success,
    Color? successContainer,
    Color? warning,
    List<Color>? gradient,
    Color? onGradient,
    Color? hairline,
    Color? walkSegment,
  }) {
    return AppColors(
      accent: accent ?? this.accent,
      success: success ?? this.success,
      successContainer: successContainer ?? this.successContainer,
      warning: warning ?? this.warning,
      gradient: gradient ?? this.gradient,
      onGradient: onGradient ?? this.onGradient,
      hairline: hairline ?? this.hairline,
      walkSegment: walkSegment ?? this.walkSegment,
    );
  }

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) return this;
    return AppColors(
      accent: Color.lerp(accent, other.accent, t)!,
      success: Color.lerp(success, other.success, t)!,
      successContainer: Color.lerp(successContainer, other.successContainer, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      gradient: [for (var i = 0; i < gradient.length; i++) Color.lerp(gradient[i], other.gradient[i], t)!],
      onGradient: Color.lerp(onGradient, other.onGradient, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      walkSegment: Color.lerp(walkSegment, other.walkSegment, t)!,
    );
  }
}

/// Corner radii from the design tokens.
abstract final class AppRadius {
  static const double card = 24;
  static const double dayCard = 22;
  static const double button = 18;
  static const double chip = 10;
  static const double sheet = 28;
}

// Hand-built schemes: every role is mapped explicitly to the approved tokens
// (no `fromSeed`, which would derive off-brand tones). Roles the tokens do not
// define (on-secondary, tertiary/error containers, inverse*) are derived from
// the same hues.
const ColorScheme _darkScheme = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFF5CD6F5),
  onPrimary: Color(0xFF00303D),
  primaryContainer: Color(0xFF0D3B4D),
  onPrimaryContainer: Color(0xFFBDEFFF),
  secondary: Color(0xFFA996FF),
  onSecondary: Color(0xFF1E0F5C),
  secondaryContainer: Color(0xFF2B2160),
  onSecondaryContainer: Color(0xFFE4DDFF),
  tertiary: Color(0xFF7DF2CF),
  onTertiary: Color(0xFF00382B),
  tertiaryContainer: Color(0xFF0B3D33),
  onTertiaryContainer: Color(0xFFC5FBEA),
  error: Color(0xFFFF6B81),
  onError: Color(0xFF4D0010),
  errorContainer: Color(0xFF5A1020),
  onErrorContainer: Color(0xFFFFD9DE),
  surface: Color(0xFF0A0E14),
  onSurface: Color(0xFFE8EDF6),
  onSurfaceVariant: Color(0xFF9AA6BC),
  surfaceDim: Color(0xFF0A0E14),
  surfaceBright: Color(0xFF1F2939),
  surfaceContainerLowest: Color(0xFF111723),
  surfaceContainerLow: Color(0xFF0E131C),
  surfaceContainer: Color(0xFF121926),
  surfaceContainerHigh: Color(0xFF18202F),
  surfaceContainerHighest: Color(0xFF1F2939),
  outline: Color(0xFF5A667D),
  outlineVariant: Color(0xFF253043),
  shadow: Color(0xFF000000),
  scrim: Color(0xFF000000),
  inverseSurface: Color(0xFFE8EDF6),
  onInverseSurface: Color(0xFF0A0E14),
  inversePrimary: Color(0xFF0A7598),
  surfaceTint: Colors.transparent,
);

const ColorScheme _lightScheme = ColorScheme(
  brightness: Brightness.light,
  primary: Color(0xFF0A7598),
  onPrimary: Color(0xFFFFFFFF),
  primaryContainer: Color(0xFFCDEFFA),
  onPrimaryContainer: Color(0xFF003646),
  secondary: Color(0xFF5B3FD6),
  onSecondary: Color(0xFFFFFFFF),
  secondaryContainer: Color(0xFFE6E0FF),
  onSecondaryContainer: Color(0xFF22107A),
  tertiary: Color(0xFF087F66),
  onTertiary: Color(0xFFFFFFFF),
  tertiaryContainer: Color(0xFFC9F2E6),
  onTertiaryContainer: Color(0xFF00382B),
  error: Color(0xFFC8283F),
  onError: Color(0xFFFFFFFF),
  errorContainer: Color(0xFFFFDADD),
  onErrorContainer: Color(0xFF5A0014),
  surface: Color(0xFFF6F8FB),
  onSurface: Color(0xFF0F1623),
  onSurfaceVariant: Color(0xFF4F5B70),
  surfaceDim: Color(0xFFD9DFEA),
  surfaceBright: Color(0xFFF6F8FB),
  surfaceContainerLowest: Color(0xFFFFFFFF),
  surfaceContainerLow: Color(0xFFEEF1F6),
  surfaceContainer: Color(0xFFE8ECF3),
  surfaceContainerHigh: Color(0xFFE1E6EF),
  surfaceContainerHighest: Color(0xFFD9DFEA),
  outline: Color(0xFF7A869B),
  outlineVariant: Color(0xFFD5DCE6),
  shadow: Color(0xFF000000),
  scrim: Color(0xFF000000),
  inverseSurface: Color(0xFF0F1623),
  onInverseSurface: Color(0xFFE8EDF6),
  inversePrimary: Color(0xFF5CD6F5),
  surfaceTint: Colors.transparent,
);

ThemeData buildDarkTheme() => _buildTheme(_darkScheme, AppColors.dark, cardColor: _darkScheme.surfaceContainer);

ThemeData buildLightTheme() =>
    _buildTheme(_lightScheme, AppColors.light, cardColor: _lightScheme.surfaceContainerLowest);

ThemeData _buildTheme(ColorScheme scheme, AppColors colors, {required Color cardColor}) {
  final base = ThemeData(brightness: scheme.brightness, useMaterial3: true, fontFamily: 'Roboto');
  const heavy = FontWeight.w800;
  final text = base.textTheme.apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface).copyWith(
        headlineLarge: base.textTheme.headlineLarge?.copyWith(fontWeight: heavy, letterSpacing: -0.6),
        headlineMedium: base.textTheme.headlineMedium?.copyWith(fontWeight: heavy, letterSpacing: -0.5),
        headlineSmall: base.textTheme.headlineSmall?.copyWith(fontWeight: heavy, letterSpacing: -0.4),
        titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
        labelSmall: base.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 1.2),
      );

  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    fontFamily: 'Roboto',
    textTheme: text,
    extensions: [colors],
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    cardTheme: CardThemeData(
      color: cardColor,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        side: BorderSide(color: colors.hairline),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.card)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primaryContainer,
      indicatorShape: const StadiumBorder(),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.button)),
        textStyle: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 0.6),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.button)),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.chip)),
      side: BorderSide(color: scheme.outlineVariant),
      selectedColor: scheme.secondaryContainer,
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.surfaceContainerHighest,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? scheme.onPrimary : scheme.outline,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? scheme.primary : scheme.surfaceContainerHighest,
      ),
    ),
  );
}
