import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../rust/api.dart';

/// Curated FlClash-inspired seed color swatch.
@immutable
class ColorSeedPreset {
  const ColorSeedPreset({required this.label, required this.color});

  final String label;
  final Color color;
}

const kDefaultSeedColor = Color(0xFF007AFF);

const kSeedColorPresets = <ColorSeedPreset>[
  ColorSeedPreset(label: '天蓝', color: Color(0xFF007AFF)),
  ColorSeedPreset(label: '琥珀', color: Color(0xFFE88B2E)),
  ColorSeedPreset(label: '翡翠', color: Color(0xFF16A34A)),
  ColorSeedPreset(label: '紫罗兰', color: Color(0xFF7C3AED)),
  ColorSeedPreset(label: '玫瑰', color: Color(0xFFE11D48)),
  ColorSeedPreset(label: '石墨', color: Color(0xFF64748B)),
];

/// Immutable appearance state driving `PrismApp` theme, HCT seed, and Liquid Glass.
@immutable
class AppearanceSettings {
  const AppearanceSettings({
    this.themeMode = ThemeMode.system,
    this.colorStyle = ColorStyle.tinted,
    this.liquidGlass = LiquidGlassQuality.standard,
    this.useDynamicColor = true,
    this.seedColor = kDefaultSeedColor,
    this.systemAccentColor,
  });

  factory AppearanceSettings.fromFfi(
    FfiAppSettings s, {
    Color? systemAccentColor,
    bool supportsDynamicColor = true,
  }) {
    final mode = switch (s.themeMode) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    final style = switch (s.colorStyle) {
      'vivid' => ColorStyle.vivid,
      'soft' => ColorStyle.soft,
      'monochrome' => ColorStyle.monochrome,
      _ => ColorStyle.tinted,
    };
    final glass = switch (s.liquidGlassQuality) {
      'ultra' => LiquidGlassQuality.ultra,
      'off' => null,
      _ => LiquidGlassQuality.standard,
    };
    final seed = s.seedColorArgb != 0
        ? Color(s.seedColorArgb)
        : kDefaultSeedColor;
    return AppearanceSettings(
      themeMode: mode,
      colorStyle: style,
      liquidGlass: glass,
      useDynamicColor: supportsDynamicColor && s.useSystemAccent,
      seedColor: seed,
      systemAccentColor: systemAccentColor,
    );
  }

  final ThemeMode themeMode;
  final ColorStyle colorStyle;
  final LiquidGlassQuality? liquidGlass;
  final bool useDynamicColor;
  final Color seedColor;
  final Color? systemAccentColor;

  /// Effective HCT seed color: prefers Android Material You wallpaper accent
  /// when dynamic mode is active and available.
  Color get effectiveSeedColor =>
      (useDynamicColor && systemAccentColor != null)
      ? systemAccentColor!
      : seedColor;

  String get themeModeKey => switch (themeMode) {
    ThemeMode.light => 'light',
    ThemeMode.dark => 'dark',
    ThemeMode.system => 'system',
  };

  String get colorStyleKey => switch (colorStyle) {
    ColorStyle.vivid => 'vivid',
    ColorStyle.soft => 'soft',
    ColorStyle.monochrome => 'monochrome',
    ColorStyle.tinted => 'tinted',
  };

  String get liquidGlassKey => switch (liquidGlass) {
    LiquidGlassQuality.ultra => 'ultra',
    LiquidGlassQuality.standard => 'standard',
    null => 'off',
  };

  int get seedColorArgb => seedColor.toARGB32();

  /// Concise Chinese summary shown under Settings -> 外观与主题.
  String get summaryLabel {
    final modeLabel = switch (themeMode) {
      ThemeMode.system => '跟随系统',
      ThemeMode.light => '浅色',
      ThemeMode.dark => '深色',
    };
    String colorLabel;
    if (useDynamicColor && systemAccentColor != null) {
      colorLabel = '动态色';
    } else {
      final preset = kSeedColorPresets
          .where((p) => p.color.toARGB32() == seedColor.toARGB32())
          .firstOrNull;
      colorLabel = preset?.label ?? seedColor.hex;
    }
    final glassLabel = switch (liquidGlass) {
      LiquidGlassQuality.standard => '标准玻璃',
      LiquidGlassQuality.ultra => '极致玻璃',
      null => '关闭玻璃',
    };
    return '$modeLabel · $colorLabel · $glassLabel';
  }

  AppearanceSettings copyWith({
    ThemeMode? themeMode,
    ColorStyle? colorStyle,
    LiquidGlassQuality? liquidGlass,
    bool clearLiquidGlass = false,
    bool? useDynamicColor,
    Color? seedColor,
    Color? systemAccentColor,
  }) {
    return AppearanceSettings(
      themeMode: themeMode ?? this.themeMode,
      colorStyle: colorStyle ?? this.colorStyle,
      liquidGlass: clearLiquidGlass ? null : (liquidGlass ?? this.liquidGlass),
      useDynamicColor: useDynamicColor ?? this.useDynamicColor,
      seedColor: seedColor ?? this.seedColor,
      systemAccentColor: systemAccentColor ?? this.systemAccentColor,
    );
  }
}
