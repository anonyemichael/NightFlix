import 'package:flutter/material.dart';

/// NightFlix design tokens: cinematic ink, plum surfaces and a violet accent.
const bg = Color(0xFF07080D);
const panel = Color(0xFF12121C);
const panelHigh = Color(0xFF211B35);
const red = Color(0xFF8B6CFF);
const redSoft = Color(0xFFB8A6FF);
const muted = Color(0xFFA9B1BF);
const gold = Color(0xFFFFC078);
const success = Color(0xFF3DDC84);
const hairline = Color(0x24FFFFFF);

ThemeData buildNightFlixTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF8B6CFF),
    brightness: Brightness.dark,
    surface: const Color(0xFF08090F),
  ).copyWith(primary: red, onPrimary: Colors.white, secondary: redSoft);

  return ThemeData(
    brightness: Brightness.dark,
    useMaterial3: true,
    scaffoldBackgroundColor: bg,
    colorScheme: scheme,
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: panelHigh,
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: panel,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: Color(0x44FFFFFF),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: panel,
      surfaceTintColor: Colors.transparent,
      indicatorColor: red.withValues(alpha: .22),
      height: 68,
      labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: states.contains(WidgetState.selected) ? Colors.white : muted,
          )),
      iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
            size: 24,
            color: states.contains(WidgetState.selected) ? Colors.white : muted,
          )),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: red,
      circularTrackColor: Color(0x22FFFFFF),
      linearTrackColor: Color(0x22FFFFFF),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: red,
      thumbColor: red,
      inactiveTrackColor: Colors.white12,
      overlayColor: red.withValues(alpha: .14),
      valueIndicatorColor: red,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: red,
        foregroundColor: Colors.white,
        disabledBackgroundColor: Colors.white12,
        disabledForegroundColor: Colors.white38,
        minimumSize: const Size(48, 50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        side: const BorderSide(color: Colors.white24),
        minimumSize: const Size(48, 50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Colors.white,
        minimumSize: const Size(48, 44),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
  );
}
