// Masaüstü sürümün (web/style.css) renkleri.
import 'package:flutter/material.dart';

class Renk {
  static const bg = Color(0xFF0B0D12);
  static const panel = Color(0xFF12151C);
  static const panel2 = Color(0xFF181C25);
  static const panel3 = Color(0xFF202532);
  static const cizgi = Color(0xFF262C3A);
  static const yazi = Color(0xFFE7EAF0);
  static const soluk = Color(0xFF8B93A7);
  static const vurgu = Color(0xFF4F8CFF);
  static const tamam = Color(0xFF2FBF71);
  static const uyari = Color(0xFFF5A524);
  static const hata = Color(0xFFF0524F);
  static const canli = Color(0xFFFF3B4E);
  static const kayit = Color(0xFF2FBF71);
  static const olay = Color(0xFFF5A524);
}

ThemeData tema() {
  final cs = ColorScheme.fromSeed(
    seedColor: Renk.vurgu,
    brightness: Brightness.dark,
    surface: Renk.panel,
    primary: Renk.vurgu,
    error: Renk.hata,
  );
  return ThemeData(
    colorScheme: cs,
    scaffoldBackgroundColor: Renk.bg,
    appBarTheme: const AppBarTheme(backgroundColor: Renk.panel, foregroundColor: Renk.yazi, elevation: 0),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Renk.panel,
      indicatorColor: Renk.vurgu.withValues(alpha: .18),
    ),
    cardTheme: CardThemeData(
      color: Renk.panel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: Renk.cizgi)),
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Renk.panel2,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Renk.cizgi)),
      enabledBorder:
          OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Renk.cizgi)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(foregroundColor: Colors.white, minimumSize: const Size(48, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
    ),
  );
}
