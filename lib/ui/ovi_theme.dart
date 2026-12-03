import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

const Color oviSeedColor = Color(0xFF395C4B);

/// Tema para uso en campo, con contraste alto y controles táctiles amplios.
ThemeData buildOviTheme() {
  const ink = Color(0xFF2E352E);
  const muted = Color(0xFF59665B);
  const canvas = Color(0xFFF2F3EE);
  const line = Color(0xFFDCE2D8);
  const white = Colors.white;
  const minimumSize = Size(64, 48);
  const buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(10)),
  );
  const fieldBorder = OutlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(10)),
    borderSide: BorderSide(color: Color(0xFF829782)),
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
    onSurface: ink,
    onSurfaceVariant: muted,
    outlineVariant: line,
    tertiary: const Color(0xFF694D0D),
    tertiaryContainer: const Color(0xFFFFE6A7),
    error: const Color(0xFF842B26),
    errorContainer: const Color(0xFFFBD4D1),
  );
  final base = ThemeData(colorScheme: colors, useMaterial3: true);

  return base.copyWith(
    scaffoldBackgroundColor: canvas,
    textTheme: base.textTheme.copyWith(
      headlineSmall: base.textTheme.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
      ),
      titleLarge: base.textTheme.titleLarge?.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w700,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w700,
      ),
      bodyLarge: base.textTheme.bodyLarge?.copyWith(height: 1.45),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(
        fontSize: 16,
        height: 1.4,
      ),
    ),
    appBarTheme: AppBarThemeData(
      backgroundColor: oviSeedColor,
      foregroundColor: white,
      systemOverlayStyle: SystemUiOverlayStyle.light,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(
        color: white,
        fontSize: 20,
        fontWeight: FontWeight.w700,
      ),
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: white,
      indicatorColor: Color(0xFFDCE5D9),
      elevation: 0,
    ),
    inputDecorationTheme: const InputDecorationThemeData(
      filled: true,
      fillColor: white,
      border: fieldBorder,
      enabledBorder: fieldBorder,
      helperMaxLines: 4,
      errorMaxLines: 4,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: minimumSize,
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
