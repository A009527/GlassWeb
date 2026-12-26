import 'package:material_ui/material_ui.dart';

/// Accent palette shared by the glass widgets.
class GlassColors {
  static const indigo = Color(0xFF6C5CE7);
  static const violet = Color(0xFFA78BFA);
  static const cyan = Color(0xFF22D3EE);
  static const pink = Color(0xFFF472B6);
  static const mint = Color(0xFF34D399);
  static const amber = Color(0xFFFBBF24);
  static const red = Color(0xFFF87171);
}

ThemeData buildGlassTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: GlassColors.indigo,
    brightness: brightness,
  );
  final base = ThemeData(
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.transparent,
  );
  final textColor = dark ? Colors.white : const Color(0xFF1E1B4B);
  return base.copyWith(
    textTheme: base.textTheme.apply(
      bodyColor: textColor,
      displayColor: textColor,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark
          ? const Color(0xFF1B1F45).withValues(alpha: 0.96)
          : Colors.white.withValues(alpha: 0.96),
      contentTextStyle: TextStyle(
        color: textColor,
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: Colors.white.withValues(alpha: dark ? 0.18 : 0.8),
        ),
      ),
      elevation: 0,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: Colors.transparent,
      elevation: 0,
    ),
    switchTheme: SwitchThemeData(
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.white
            : (dark ? Colors.white.withValues(alpha: 0.8) : Colors.white),
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? GlassColors.indigo.withValues(alpha: 0.85)
            : Colors.white.withValues(alpha: dark ? 0.14 : 0.5),
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: GlassColors.cyan,
      selectionColor: GlassColors.cyan.withValues(alpha: 0.3),
      selectionHandleColor: GlassColors.cyan,
    ),
    dividerColor: Colors.white.withValues(alpha: dark ? 0.12 : 0.5),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    // Predictive back: the previous route follows the system back gesture.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        TargetPlatform.iOS: PredictiveBackPageTransitionsBuilder(),
      },
    ),
  );
}
