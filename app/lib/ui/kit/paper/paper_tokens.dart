import 'package:flutter/material.dart';

import '../props.dart';

// The tokens of the paper kit, copied from my-player. Every paper widget uses
// only these values.

const kMonoFont = 'DroidSansMono';

class KAssets {
  static const paper = 'assets/textures/paper.png';
  static const chalk = 'assets/textures/chalk.png';
}

class KSpace {
  static const s1 = 4.0;
  static const s2 = 8.0;
  static const s3 = 12.0;
  static const s4 = 14.0;
  static const s5 = 20.0;
  static const s6 = 26.0;
  static const s7 = 36.0;
  static const s8 = 48.0;
}

class KTextSize {
  static const xs = 11.0;
  static const sm = 13.0;
  static const md = 15.0;
  static const lg = 17.0;
  static const xl = 22.0;
  static const xxl = 30.0;
}

class KWeight {
  static const regular = FontWeight.w400;
  static const medium = FontWeight.w500;
  static const bold = FontWeight.w600;
}

class KRadius {
  static const sm = 4.0;
  static const md = 8.0;
  static const lg = 22.0;

  /// The buttons and the boxes in a sheet.
  static const button = 12.0;
  static const box = 14.0;
}

class KShadow {
  static const side = [
    BoxShadow(color: Color(0x1F3C2314), offset: Offset(2, 0), blurRadius: 6),
  ];
  static const panel = [
    BoxShadow(color: Color(0x593C2314), offset: Offset(0, 10), blurRadius: 30),
  ];
}

class KMotion {
  static const fast = Duration(milliseconds: 150);
  static const medium = Duration(milliseconds: 250);
  static const slow = Duration(milliseconds: 350);
  static const curve = Curves.easeOutCubic;
}

class KLayout {
  static const phoneMaxWidth = 840.0;
  static const sidebarWidth = 232.0;
  static const sheetMaxWidth = 480.0;
  static const questionMaxWidth = 360.0;
  static const hourHeight = 44.0;
}

class KColors extends ThemeExtension<KColors> {
  const KColors({
    required this.bg,
    required this.surface,
    required this.surfaceRaised,
    required this.text,
    required this.textMuted,
    required this.border,
    required this.primary,
    required this.primaryText,
    required this.danger,
    required this.warning,
    required this.warningBg,
    required this.success,
    required this.info,
    required this.control,
    required this.hover,
    required this.knob,
    required this.chalkBg,
    required this.chalkText,
    required this.chalkGreen,
    required this.chalkRed,
    required this.chalkBlue,
    required this.paperTint,
  });

  final Color bg;
  final Color surface;
  final Color surfaceRaised;
  final Color text;
  final Color textMuted;
  final Color border;
  final Color primary;
  final Color primaryText;
  final Color danger;
  final Color warning;
  final Color warningBg;
  final Color success;
  final Color info;

  Color get calendarWork => info;
  Color get calendarPersonal => success;
  Color get taskAccent => primary;

  /// The quiet fill of chips, icons and round buttons in a sheet.
  Color get fill => primary.withValues(alpha: 0.13);

  /// Lies between the page and a sheet.
  static const barrier = Color(0x592B1A10);
  final Color control;
  final Color hover;
  final Color knob;
  final Color chalkBg;
  final Color chalkText;
  final Color chalkGreen;
  final Color chalkRed;
  final Color chalkBlue;

  /// Lies on top of the paper texture. The texture is light, so the dark theme covers most of it.
  final Color paperTint;

  static const light = KColors(
    bg: Color(0xFFF1ECE2),
    surface: Color(0xFFF6F2EA),
    surfaceRaised: Color(0xFFFBF8F2),
    text: Color(0xFF4B3022),
    textMuted: Color(0xFF8A5A44),
    border: Color(0xFFE2D9C8),
    primary: Color(0xFF8A5A44),
    primaryText: Color(0xFFF1ECE2),
    danger: Color(0xFFC62F2F),
    warning: Color(0xFF9A5B00),
    warningBg: Color(0xFFF6DFC6),
    success: Color(0xFF3B9D3B),
    info: Color(0xFF1D4F9A),
    control: Color(0xFFE2D9C8),
    hover: Color(0xFFECE4D6),
    knob: Color(0xFFFFFFFF),
    chalkBg: Color(0xFF2A2A2A),
    chalkText: Color(0xFFF1F1EC),
    chalkGreen: Color(0xFF8EE08F),
    chalkRed: Color(0xFFFF8A86),
    chalkBlue: Color(0xFF83DEFA),
    paperTint: Color(0x00000000),
  );

  static const dark = KColors(
    bg: Color(0xFF23201C),
    surface: Color(0xFF2C2824),
    surfaceRaised: Color(0xFF36302A),
    text: Color(0xFFE8DCCB),
    textMuted: Color(0xFFC08A6E),
    border: Color(0xFF3D3730),
    primary: Color(0xFFC08A6E),
    primaryText: Color(0xFF23201C),
    danger: Color(0xFFEF6461),
    warning: Color(0xFFE0A050),
    warningBg: Color(0xFF4A3626),
    success: Color(0xFF5CC25C),
    info: Color(0xFF7FA8E8),
    control: Color(0xFF8A8A8A),
    hover: Color(0xFF36302A),
    knob: Color(0xFFFFFFFF),
    chalkBg: Color(0xFF1C1C1C),
    chalkText: Color(0xFFF1F1EC),
    chalkGreen: Color(0xFF7FD180),
    chalkRed: Color(0xFFF07D79),
    chalkBlue: Color(0xFF76CBE6),
    paperTint: Color(0xE623201C),
  );

  static KColors of(BuildContext context) =>
      Theme.of(context).extension<KColors>() ?? light;

  @override
  KColors copyWith() => this;

  @override
  KColors lerp(KColors? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// The color of a tone.
Color paperToneColor(KColors c, TgTone tone) => switch (tone) {
  TgTone.neutral => c.textMuted,
  TgTone.info => c.info,
  TgTone.success => c.success,
  TgTone.warning => c.warning,
  TgTone.danger => c.danger,
};

/// The color of a calendar color key: `task`, `work`, `personal` or `#RRGGBB`.
Color paperCalendarColor(KColors c, TgColorKey key) {
  switch (key) {
    case 'task':
      return c.taskAccent;
    case 'work':
      return c.calendarWork;
    case 'personal':
      return c.calendarPersonal;
  }
  final hex = key.startsWith('#') ? key.substring(1) : key;
  final value = int.tryParse(hex, radix: 16);
  if (hex.length == 6 && value != null) return Color(0xFF000000 | value);
  return c.taskAccent;
}

/// The fill of a calendar item: the warning tint for a task, else a light
/// tint of the calendar color.
Color paperCalendarFill(KColors c, TgColorKey key) => key == 'task'
    ? c.warningBg
    : Color.alphaBlend(
        paperCalendarColor(c, key).withValues(alpha: 0.16),
        c.surface,
      );

/// The check box mark before the title of a task on the calendar.
InlineSpan paperTaskMark(bool done, Color color) => WidgetSpan(
  alignment: PlaceholderAlignment.middle,
  child: Padding(
    padding: const EdgeInsets.only(right: 3),
    child: Icon(
      done ? Icons.check_box_outlined : Icons.check_box_outline_blank,
      size: 12,
      color: color,
    ),
  ),
);
