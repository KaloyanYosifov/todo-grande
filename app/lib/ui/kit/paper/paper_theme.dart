import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import 'paper_tokens.dart';

ThemeData paperLightTheme() => _build(KColors.light, Brightness.light);

ThemeData paperDarkTheme() => _build(KColors.dark, Brightness.dark);

/// The text style of everything on the chalkboard.
TextStyle chalkTextStyle(KColors c) => TextStyle(
  fontFamily: kMonoFont,
  color: c.chalkText,
  fontSize: KTextSize.md,
  height: 1.4,
);

ThemeData _build(KColors c, Brightness brightness) {
  final scheme = ColorScheme(
    brightness: brightness,
    primary: c.primary,
    onPrimary: c.primaryText,
    secondary: c.primary,
    onSecondary: c.primaryText,
    // The color of the links in a note.
    tertiary: c.info,
    onTertiary: c.knob,
    error: c.danger,
    onError: c.knob,
    surface: c.surface,
    onSurface: c.text,
    outline: c.border,
    outlineVariant: c.border,
  );
  final base = ThemeData(
    brightness: brightness,
    colorScheme: scheme,
    useMaterial3: true,
  );
  final text = base.textTheme.apply(bodyColor: c.text, displayColor: c.text);
  return base.copyWith(
    scaffoldBackgroundColor: c.bg,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.android: FadeUpPageTransitionsBuilder(),
        TargetPlatform.macOS: FadeUpPageTransitionsBuilder(),
        TargetPlatform.linux: FadeUpPageTransitionsBuilder(),
        TargetPlatform.windows: FadeUpPageTransitionsBuilder(),
        TargetPlatform.fuchsia: FadeUpPageTransitionsBuilder(),
      },
    ),
    canvasColor: c.bg,
    dividerColor: c.border,
    dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),
    textTheme: text.copyWith(
      titleLarge: text.titleLarge?.copyWith(
        fontSize: KTextSize.xl,
        fontWeight: KWeight.medium,
      ),
      titleMedium: text.titleMedium?.copyWith(
        fontSize: KTextSize.lg,
        fontWeight: KWeight.medium,
      ),
      bodyLarge: text.bodyLarge?.copyWith(fontSize: KTextSize.md),
      bodyMedium: text.bodyMedium?.copyWith(fontSize: KTextSize.md),
      bodySmall: text.bodySmall?.copyWith(
        fontSize: KTextSize.xs,
        color: c.textMuted,
      ),
      labelMedium: text.labelMedium?.copyWith(
        fontSize: KTextSize.sm,
        color: c.textMuted,
      ),
    ),
    iconTheme: IconThemeData(color: c.primary),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: c.primary,
        foregroundColor: c.primaryText,
        enabledMouseCursor: SystemMouseCursors.click,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KRadius.sm),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: c.primary,
        side: BorderSide(color: c.primary),
        enabledMouseCursor: SystemMouseCursors.click,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KRadius.sm),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: c.primary,
        enabledMouseCursor: SystemMouseCursors.click,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(enabledMouseCursor: SystemMouseCursors.click),
    ),
    listTileTheme: const ListTileThemeData(
      mouseCursor: WidgetStateMouseCursor.clickable,
    ),
    popupMenuTheme: const PopupMenuThemeData(
      mouseCursor: WidgetStateMouseCursor.clickable,
    ),
    switchTheme: const SwitchThemeData(
      mouseCursor: WidgetStateMouseCursor.clickable,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(KRadius.lg),
        borderSide: BorderSide(color: c.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(KRadius.lg),
        borderSide: BorderSide(color: c.border),
      ),
      hintStyle: TextStyle(color: c.textMuted),
    ),
    dialogTheme: const DialogThemeData(barrierColor: KColors.barrier),
    bottomSheetTheme: const BottomSheetThemeData(
      modalBarrierColor: KColors.barrier,
    ),
    extensions: [c],
  );
}

/// A new page fades in and rises a little.
class FadeUpPageTransitionsBuilder extends PageTransitionsBuilder {
  const FadeUpPageTransitionsBuilder();

  static final _fade = CurveTween(curve: KMotion.curve);
  static final _rise = Tween(
    begin: const Offset(0, 0.015),
    end: Offset.zero,
  ).chain(_fade);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => FadeTransition(
    opacity: animation.drive(_fade),
    child: SlideTransition(position: animation.drive(_rise), child: child),
  );
}
