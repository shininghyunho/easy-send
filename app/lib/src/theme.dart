import 'package:flutter/material.dart';

const _green = Color(0xFF0A5F46);
const _ink = Color(0xFF07291F);
const _softInk = Color(0xFF2B4F43);

ThemeData buildTheme() {
  final colors = ColorScheme.fromSeed(seedColor: _green).copyWith(
    primary: _green,
    onPrimary: Colors.white,
    secondaryContainer: const Color(0xFFE2ECE8),
    onSecondaryContainer: _green,
    onSurface: _ink,
    onSurfaceVariant: _softInk,
    error: const Color(0xFFA3261C),
    errorContainer: const Color(0xFFFBE3DF),
    onErrorContainer: const Color(0xFFA3261C),
  );
  const buttonStyle = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size(56, 44)),
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 18)),
  );
  return ThemeData(
    colorScheme: colors,
    iconTheme: const IconThemeData(color: _ink),
    filledButtonTheme: const FilledButtonThemeData(style: buttonStyle),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: _green,
        minimumSize: const Size.square(44),
        iconSize: 20,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white.withValues(alpha: .8),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
    ),
    // 떠 있는 탭 막대를 가리지 않게 그 위에 띄운다
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

/// 왼쪽에 티켓, 오른쪽에 목록을 둘 만큼 넓은 화면인지.
bool isWideLayout(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  final factor = textFactor(context);
  return size.width >= 720 * factor && size.height >= 560 * factor;
}

/// 글자 크기 설정에 맞춰 높이도 함께 키우기 위한 배율.
double textFactor(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(14) / 14;
