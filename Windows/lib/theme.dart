import 'package:flutter/material.dart';

/// ZAKARShared/AppTheme.swift의 디자인 규칙 v2 (차콜 + 골드 다크)
abstract final class C {
  static const background = Color(0xFF121115);
  static const card = Color(0xFF1C1A20);
  static const elevated = Color(0xFF26232B);
  static const text = Color(0xFFF2EFE8);
  static const textSecondary = Color(0xFFA9A4AE);
  static const accent = Color(0xFFD4AF37);
  static const onAccent = Color(0xFF1A1508);
  static const destructive = Color(0xFFE5675F);
  static const hairline = Color(0x1AFFFFFF);
}

final _shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
const _padding = EdgeInsets.symmetric(horizontal: 18, vertical: 16);

final zakarTheme = ThemeData(
  brightness: Brightness.dark,
  fontFamily: 'Malgun Gothic',
  scaffoldBackgroundColor: C.background,
  colorScheme: const ColorScheme.dark(
    primary: C.accent, onPrimary: C.onAccent, secondary: C.accent, onSecondary: C.onAccent,
    surface: C.card, onSurface: C.text, error: C.destructive, outline: C.hairline,
  ),
  textTheme: const TextTheme(
    headlineSmall: TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
    titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
    titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
    bodyMedium: TextStyle(fontSize: 14, height: 1.45),
  ).apply(bodyColor: C.text, displayColor: C.text).copyWith(
    bodySmall: const TextStyle(fontSize: 13, height: 1.4, color: C.textSecondary, fontFamily: 'Malgun Gothic'),
  ),
  filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(shape: _shape, padding: _padding)),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      shape: _shape, padding: _padding, foregroundColor: C.text, backgroundColor: C.elevated,
      side: const BorderSide(color: C.hairline),
    ),
  ),
  textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: C.textSecondary, shape: _shape)),
  inputDecorationTheme: InputDecorationTheme(
    filled: true, fillColor: C.elevated,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: C.hairline)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: C.hairline)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: C.accent)),
  ),
  dialogTheme: DialogThemeData(backgroundColor: C.card, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
  snackBarTheme: const SnackBarThemeData(
    backgroundColor: C.elevated, contentTextStyle: TextStyle(color: C.text, fontFamily: 'Malgun Gothic'),
    behavior: SnackBarBehavior.floating, width: 420,
  ),
  progressIndicatorTheme: const ProgressIndicatorThemeData(color: C.accent, linearTrackColor: C.elevated),
);

class CardBox extends StatelessWidget {
  const CardBox({super.key, required this.child, this.highlighted = false});
  final Widget child;
  final bool highlighted;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: highlighted ? C.elevated : C.card,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: highlighted ? C.accent : C.hairline, width: highlighted ? 2 : 1),
    ),
    child: child,
  );
}

Future<void> showError(BuildContext context, String title, String message) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(title), content: Text(message),
    actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('확인'))],
  ),
);

Future<bool> confirm(BuildContext context, {required String title, required String message, required String action}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title), content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    ) ??
    false;
