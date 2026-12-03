import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

const Color oviSeedColor = Color(0xFF395C4B);

/// Tema para uso en campo, con contraste alto y controles táctiles amplios.
ThemeData buildOviTheme() {
  const ink = Color(0xFF18211B);
  const muted = Color(0xFF454F46);
  const canvas = Color(0xFFF6F5EE);
  const line = Color(0xFFC5CABF);
  const white = Colors.white;
  const minimumSize = Size(64, 48);
  const buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(8)),
  );
  const fieldBorder = OutlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(8)),
    borderSide: BorderSide(color: Color(0xFF626E64)),
  );

  final colors = ColorScheme.fromSeed(seedColor: oviSeedColor).copyWith(
    primary: oviSeedColor,
    onPrimary: white,
    primaryContainer: const Color(0xFFDCE5D9),
    onPrimaryContainer: const Color(0xFF304D3D),
    secondaryContainer: const Color(0xFFE1E5DD),
    onSecondaryContainer: ink,
    surface: white,
    surfaceContainerLow: const Color(0xFFF7F8F5),
    surfaceContainer: const Color(0xFFF0F0E8),
    onSurface: ink,
    onSurfaceVariant: muted,
    outlineVariant: line,
    outline: const Color(0xFF626E64),
    tertiary: const Color(0xFF694D0D),
    tertiaryContainer: const Color(0xFFFFE6A7),
    error: const Color(0xFF842B26),
    errorContainer: const Color(0xFFFBD4D1),
  );
  final base = ThemeData(colorScheme: colors, useMaterial3: true);

  return base.copyWith(
    scaffoldBackgroundColor: canvas,
    dividerTheme: const DividerThemeData(color: line, space: 1),
    cardTheme: const CardThemeData(
      color: white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.symmetric(vertical: 4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(8)),
        side: BorderSide(color: line),
      ),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: white,
      surfaceTintColor: Colors.transparent,
      shape: buttonShape,
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ink,
      contentTextStyle: TextStyle(color: white, fontSize: 16),
      shape: buttonShape,
    ),
    textTheme: base.textTheme.copyWith(
      headlineSmall: base.textTheme.headlineSmall?.copyWith(
        fontSize: 28,
        height: 1.12,
        fontWeight: FontWeight.w700,
      ),
      titleLarge: base.textTheme.titleLarge?.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w700,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w700,
      ),
      bodyLarge: base.textTheme.bodyLarge?.copyWith(fontSize: 17, height: 1.35),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(
        fontSize: 16,
        height: 1.4,
      ),
    ),
    appBarTheme: AppBarThemeData(
      backgroundColor: white,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: SystemUiOverlayStyle.dark,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(
        color: ink,
        fontSize: 20,
        fontWeight: FontWeight.w700,
      ),
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: white,
      indicatorColor: Color(0xFFDCE5D9),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    inputDecorationTheme: const InputDecorationThemeData(
      filled: true,
      fillColor: white,
      border: fieldBorder,
      enabledBorder: fieldBorder,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(8)),
        borderSide: BorderSide(color: oviSeedColor, width: 2),
      ),
      contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      helperMaxLines: 4,
      errorMaxLines: 4,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 56),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: buttonShape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: minimumSize,
        shape: buttonShape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: minimumSize, shape: buttonShape),
    ),
  );
}
