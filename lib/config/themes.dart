// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

abstract class FluffyThemes {
  static const double columnWidth = 380.0;

  static bool get discordStyle => isCompact;

  static double get maxTimelineWidth =>
      isCompact ? double.infinity : columnWidth * 2;

  static bool get isCompact => PlatformInfos.isDesktop;

  static double get navRailWidth => isCompact ? 64.0 : 80.0;

  static double get navRailItemHeight => isCompact ? 52.0 : 64.0;

  static double get navRailIconSize => isCompact ? 40.0 : 48.0;

  static double get sidebarWidth => isCompact ? 300.0 : columnWidth;

  static const double minSidebarWidth = 240.0;

  static const double maxSidebarWidth = 500.0;

  static double get listAvatarSize => isCompact ? 36.0 : 48.0;

  static double get headerHeight => isCompact ? 56.0 : 72.0;

  static bool isColumnModeByWidth(double width) => isCompact
      ? width > sidebarWidth + navRailWidth + columnWidth
      : width > columnWidth * 2 + navRailWidth;

  static bool isColumnMode(BuildContext context) =>
      isColumnModeByWidth(MediaQuery.sizeOf(context).width);

  static bool isThreeColumnMode(BuildContext context) =>
      MediaQuery.sizeOf(context).width > FluffyThemes.columnWidth * 3.5;

  static LinearGradient backgroundGradient(BuildContext context, int alpha) {
    final colorScheme = Theme.of(context).colorScheme;
    return LinearGradient(
      begin: Alignment.topCenter,
      colors: [
        colorScheme.primaryContainer.withAlpha(alpha),
        colorScheme.secondaryContainer.withAlpha(alpha),
        colorScheme.tertiaryContainer.withAlpha(alpha),
        colorScheme.primaryContainer.withAlpha(alpha),
      ],
    );
  }

  static const Duration animationDuration = Duration(milliseconds: 250);
  static const Curve animationCurve = Curves.easeInOut;

  static ColorScheme buildColorScheme(Brightness brightness, Color? seed) {
    if (seed != null) {
      return ColorScheme.fromSeed(
        brightness: brightness,
        seedColor: seed,
        dynamicSchemeVariant: DynamicSchemeVariant.rainbow,
      );
    }

    return brightness == Brightness.dark
        ? ElementColors.darkScheme
        : ElementColors.lightScheme;
  }

  static ThemeData buildTheme(
    BuildContext context,
    Brightness brightness, [
    Color? seed,
  ]) {
    final ColorScheme colorScheme = buildColorScheme(brightness, seed);
    const StadiumBorder pillShape = StadiumBorder();
    final isColumnMode = FluffyThemes.isColumnMode(context);
    final dividerColor = brightness == Brightness.dark
        ? colorScheme.surfaceContainerHighest
        : colorScheme.surfaceContainer;
    return ThemeData(
      fontFamilyFallback: const <String>['Twemoji'],
      visualDensity: isCompact ? VisualDensity.compact : VisualDensity.standard,
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      dividerColor: dividerColor,
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          iconColor: colorScheme.onSurface,
          disabledIconColor: colorScheme.onSurface,
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        selectionColor: colorScheme.onSurface.withAlpha(128),
        selectionHandleColor: colorScheme.secondary,
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppConfig.borderRadius / 2),
        ),
        contentPadding: const EdgeInsets.all(12),
      ),
      chipTheme: ChipThemeData(
        showCheckmark: false,
        backgroundColor: colorScheme.surfaceContainer,
        side: BorderSide.none,
        labelStyle: isCompact ? const TextStyle(fontSize: 13) : null,
        padding: isCompact
            ? const EdgeInsets.symmetric(horizontal: 4, vertical: 0)
            : null,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppConfig.borderRadius),
        ),
      ),
      appBarTheme: AppBarTheme(
        toolbarHeight: isColumnMode ? headerHeight : 56,
        surfaceTintColor: isColumnMode ? colorScheme.surface : null,
        backgroundColor: isColumnMode ? colorScheme.surface : null,
        actionsPadding: isColumnMode
            ? const EdgeInsets.symmetric(horizontal: 16.0)
            : null,
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: brightness.reversed,
          statusBarBrightness: brightness,
          systemNavigationBarIconBrightness: brightness.reversed,
          systemNavigationBarColor: colorScheme.surface,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colorScheme.onSurface,
          side: BorderSide(width: 1, color: colorScheme.outline),
          shape: pillShape,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colorScheme.onSurface,
          foregroundColor: colorScheme.surface,
          shape: pillShape,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(shape: pillShape),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
        shape: pillShape,
      ),
      scaffoldBackgroundColor: colorScheme.surface,
      progressIndicatorTheme: ProgressIndicatorThemeData(
        strokeCap: StrokeCap.round,
        color: colorScheme.primary,
        refreshBackgroundColor: colorScheme.primaryContainer,
      ),
      snackBarTheme: isColumnMode
          ? const SnackBarThemeData(
              showCloseIcon: true,
              behavior: SnackBarBehavior.floating,
              width: FluffyThemes.columnWidth * 1.5,
            )
          : const SnackBarThemeData(behavior: SnackBarBehavior.floating),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: colorScheme.onSurface,
          foregroundColor: colorScheme.surface,
          shape: pillShape,
          elevation: 0,
          padding: const EdgeInsets.all(16),
          textStyle: const TextStyle(fontSize: 16),
        ),
      ),
    );
  }
}

extension on Brightness {
  Brightness get reversed =>
      this == Brightness.dark ? Brightness.light : Brightness.dark;
}

abstract class ElementColors {
  static const Color accentDark = Color(0xFF4F8BFF);
  static const Color accentLight = Color(0xFF2F6BDB);

  static final ColorScheme darkScheme =
      ColorScheme.fromSeed(
        brightness: Brightness.dark,
        seedColor: accentDark,
      ).copyWith(
        primary: accentDark,
        onPrimary: Colors.white,
        primaryContainer: const Color(0xFF22345C),
        onPrimaryContainer: const Color(0xFFE3EAFF),
        secondary: const Color(0xFF9A9A9A),
        onSecondary: const Color(0xFF0B0B0B),
        secondaryContainer: const Color(0xFF2A2A2A),
        onSecondaryContainer: const Color(0xFFEDEDED),
        tertiary: const Color(0xFF3BA55D),
        tertiaryContainer: const Color(0xFF1F1F1F),
        onTertiaryContainer: const Color(0xFFE6E6E6),
        error: const Color(0xFFF23F43),
        onError: Colors.white,
        errorContainer: const Color(0xFF4A2326),
        onErrorContainer: const Color(0xFFFFB4AE),
        surface: const Color(0xFF161616),
        onSurface: const Color(0xFFE6E6E6),
        onSurfaceVariant: const Color(0xFF9A9A9A),
        surfaceDim: const Color(0xFF0B0B0B),
        surfaceBright: const Color(0xFF2A2A2A),
        surfaceContainerLowest: const Color(0xFF0B0B0B),
        surfaceContainerLow: const Color(0xFF111111),
        surfaceContainer: const Color(0xFF1F1F1F),
        surfaceContainerHigh: const Color(0xFF282828),
        surfaceContainerHighest: const Color(0xFF323232),
        surfaceTint: Colors.transparent,
        outline: const Color(0xFF3A3A3A),
        outlineVariant: const Color(0xFF262626),
        inverseSurface: const Color(0xFFE6E6E6),
        onInverseSurface: const Color(0xFF0B0B0B),
        inversePrimary: accentLight,
      );

  static final ColorScheme lightScheme =
      ColorScheme.fromSeed(
        brightness: Brightness.light,
        seedColor: accentDark,
      ).copyWith(
        primary: accentLight,
        onPrimary: Colors.white,
        primaryContainer: const Color(0xFFDCE6FF),
        onPrimaryContainer: const Color(0xFF1B2440),
        secondary: const Color(0xFF5C5E66),
        onSecondary: Colors.white,
        secondaryContainer: const Color(0xFFD7D9DC),
        onSecondaryContainer: const Color(0xFF060607),
        tertiary: const Color(0xFF248046),
        tertiaryContainer: const Color(0xFFEBEDEF),
        onTertiaryContainer: const Color(0xFF060607),
        error: const Color(0xFFDA373C),
        onError: Colors.white,
        errorContainer: const Color(0xFFFFE9E6),
        onErrorContainer: const Color(0xFF9F0D1E),
        surface: Colors.white,
        onSurface: const Color(0xFF060607),
        onSurfaceVariant: const Color(0xFF5C5E66),
        surfaceDim: const Color(0xFFE3E5E8),
        surfaceBright: Colors.white,
        surfaceContainerLowest: const Color(0xFFE3E5E8),
        surfaceContainerLow: const Color(0xFFF2F3F5),
        surfaceContainer: const Color(0xFFEBEDEF),
        surfaceContainerHigh: const Color(0xFFE1E3E6),
        surfaceContainerHighest: const Color(0xFFD7D9DC),
        surfaceTint: Colors.transparent,
        outline: const Color(0xFFC4C9CE),
        outlineVariant: const Color(0xFFE3E5E8),
        inverseSurface: const Color(0xFF060607),
        onInverseSurface: Colors.white,
        inversePrimary: accentDark,
      );
}

extension BubbleColorTheme on ThemeData {
  Color get bubbleColor => colorScheme.primaryContainer;

  Color get onBubbleColor => colorScheme.onPrimaryContainer;

  Color get secondaryBubbleColor => colorScheme.surfaceContainerHigh;
}
