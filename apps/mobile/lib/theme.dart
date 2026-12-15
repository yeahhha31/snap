import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

const snapCardGap = 12.0;
const snapAccent = Color(0xFF3557FF);

Color snapPositive(Brightness brightness) => brightness == Brightness.dark
    ? const Color(0xFF75BC97)
    : const Color(0xFF228360);

ThemeData snapTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final background = dark ? Colors.black : const Color(0xFFF2F2F7);
  final card = dark ? const Color(0xFF191919) : Colors.white;
  final foreground = dark ? Colors.white : const Color(0xFF171B1D);
  final muted = dark ? const Color(0xFF9A9A9A) : const Color(0xFF686868);
  final secondary = dark ? const Color(0xFF303030) : const Color(0xFFE7E7E6);

  final colors =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF777777),
        brightness: brightness,
      ).copyWith(
        primary: foreground,
        onPrimary: card,
        secondary: foreground,
        onSecondary: card,
        surface: card,
        onSurface: foreground,
        onSurfaceVariant: muted,
        secondaryContainer: secondary,
        onSecondaryContainer: foreground,
        outlineVariant: secondary,
        error: dark ? const Color(0xFFF18585) : const Color(0xFFB63F45),
      );

  const dialogShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(24)),
  );
  final theme = ThemeData(
    colorScheme: colors,
    scaffoldBackgroundColor: background,
    useMaterial3: true,
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        for (final platform in TargetPlatform.values)
          platform: const CupertinoPageTransitionsBuilder(),
      },
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: card,
      indicatorColor: secondary,
      labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
      height: 66,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      foregroundColor: foreground,
      surfaceTintColor: Colors.transparent,
    ),
    cardTheme: CardThemeData(
      clipBehavior: Clip.antiAlias,
      color: card,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: snapCardGap / 2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: card,
      surfaceTintColor: Colors.transparent,
      shape: dialogShape,
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: card,
      surfaceTintColor: Colors.transparent,
      shape: dialogShape,
      rangePickerBackgroundColor: card,
      rangePickerSurfaceTintColor: Colors.transparent,
      rangeSelectionBackgroundColor: secondary,
      todayBorder: BorderSide(color: muted),
    ),
    timePickerTheme: TimePickerThemeData(
      backgroundColor: card,
      shape: dialogShape,
      dialBackgroundColor: secondary,
      hourMinuteColor: secondary,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      showDragHandle: true,
      backgroundColor: card,
      modalBackgroundColor: card,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: muted,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
    ),
  );

  return theme.copyWith(
    textTheme: theme.textTheme.copyWith(
      displaySmall: theme.textTheme.displaySmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -1.6,
        height: 1.08,
      ),
      headlineMedium: theme.textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.8,
      ),
      titleLarge: theme.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w600,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
  );
}
