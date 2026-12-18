import 'package:flutter/material.dart';

abstract final class ParkColors {
  static const navy = Color(0xFF10233E);
  static const ink = Color(0xFF13243B);
  static const blue = Color(0xFF2455D6);
  static const teal = Color(0xFF17B29A);
  static const muted = Color(0xFF52657D);
  static const light = Color(0xFFF5F7FB);
  static const line = Color(0xFFE8EDF4);
  static const paleBlue = Color(0xFFEAF0FF);
  static const paleGreen = Color(0xFFE8F8F2);
  static const green = Color(0xFF087457);
}

ThemeData parkTheme({bool dark = false}) => ThemeData(
  useMaterial3: true,
  fontFamily: 'Inter',
  brightness: dark ? Brightness.dark : Brightness.light,
  scaffoldBackgroundColor: dark ? const Color(0xFF101824) : ParkColors.light,
  colorScheme: ColorScheme.fromSeed(
    seedColor: ParkColors.blue,
    brightness: dark ? Brightness.dark : Brightness.light,
    primary: dark ? const Color(0xFF91B9FF) : ParkColors.blue,
    surface: dark ? const Color(0xFF1B293C) : Colors.white,
  ),
  dividerColor: dark ? const Color(0xFF35465C) : ParkColors.line,
  appBarTheme: const AppBarTheme(centerTitle: false, scrolledUnderElevation: 0),
  textTheme: TextTheme(
    bodyMedium: TextStyle(
      color: dark ? Colors.white : ParkColors.ink,
      fontSize: 14,
    ),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: dark ? const Color(0xFF1C293A) : ParkColors.light,
    hintStyle: TextStyle(
      color: dark ? const Color(0xFFB0C0D4) : ParkColors.muted,
      fontSize: 14,
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 17),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(
        color: dark ? const Color(0xFF536A86) : ParkColors.line,
      ),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(
        color: dark ? const Color(0xFF536A86) : ParkColors.line,
      ),
    ),
  ),
);
