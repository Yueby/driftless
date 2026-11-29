import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import 'appearance_state.dart';
import 'glyphs.dart';
import 'widgets.dart';

const _themeModeSegments = <(ThemeMode, String)>[
  (ThemeMode.system, '跟随系统'),
  (ThemeMode.light, '浅色'),
  (ThemeMode.dark, '深色'),
];

const _colorStyleSegments = <(ColorStyle, String)>[
  (ColorStyle.tinted, '染色'),
  (ColorStyle.vivid, '生动'),
  (ColorStyle.soft, '柔和'),
  (ColorStyle.monochrome, '单色'),
];

const _glassSegments = <(String, String)>[
  ('standard', '标准'),
  ('ultra', '极致'),
  ('off', '关闭'),
];

/// Appearance customization page with instant live preview:
/// - 主题: 主题模式 (跟随系统 / 浅色 / 深色), 主题色 (动态色 + 6 presets), 色彩风格
/// - 液态玻璃: 标准 / 极致 / 关闭
class AppearanceView extends StatelessWidget {
  const AppearanceView({
    super.key,
    required this.settings,
    required this.onChanged,
  });

  final AppearanceSettings settings;
  final ValueChanged<AppearanceSettings> onChanged;

  String get _glassKey => switch (settings.liquidGlass) {
    LiquidGlassQuality.standard => 'standard',
    LiquidGlassQuality.ultra => 'ultra',
    null => 'off',
  };

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final hasDynamic = settings.systemAccentColor != null;
    final sectionGap = ViewScope.isMobileOf(context)
        ? AppSpacing.md
        : AppSpacing.lg;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: sectionGap,
      children: [
        // 1. Theme Mode, Seed Swatches & Color Style
        SectionCard(
          info: const Info(label: '主题', glyph: DriftlessGlyphs.brightness),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.xs,
                  AppSpacing.lg,
                  AppSpacing.lg,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.sm,
                  children: [
                    Text('模式', style: context.listTitleStyle),
                    DriftlessSegmentedControl<ThemeMode>(
                      segments: _themeModeSegments,
                      value: settings.themeMode,
                      onChanged: (mode) =>
                          onChanged(settings.copyWith(themeMode: mode)),
                    ),
                  ],
                ),
              ),
              const CardRowDivider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.lg,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.md,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      spacing: AppSpacing.sm,
                      children: [
                        Text('主题色', style: context.listTitleStyle),
                        DriftlessChip(
                          label: settings.useDynamicColor && hasDynamic
                              ? '动态 · ${settings.effectiveSeedColor.hex}'
                              : settings.effectiveSeedColor.hex,
                          tone: ChipTone.neutral,
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: AppSpacing.md,
                      runSpacing: AppSpacing.md,
                      children: [
                        if (Platform.isAndroid)
                          _ColorSwatchButton(
                            label: '动态色',
                            color: settings.systemAccentColor ?? cs.primary,
                            isDynamic: true,
                            available: hasDynamic,
                            selected: settings.useDynamicColor && hasDynamic,
                            onPressed: () {
                              if (!hasDynamic) {
                                BannerHost.maybeOf(context)?.show(
                                  '需 Android 12 及以上版本支持壁纸动态取色',
                                  level: BannerLevel.info,
                                );
                                return;
                              }
                              onChanged(
                                settings.copyWith(useDynamicColor: true),
                              );
                              BannerHost.maybeOf(context)?.show(
                                '已启用系统动态主题色',
                                level: BannerLevel.success,
                              );
                            },
                          ),
                        for (final preset in kSeedColorPresets)
                          _ColorSwatchButton(
                            label: preset.label,
                            color: preset.color,
                            selected:
                                (!settings.useDynamicColor || !hasDynamic) &&
                                settings.seedColor == preset.color,
                            onPressed: () => onChanged(
                              settings.copyWith(
                                useDynamicColor: false,
                                seedColor: preset.color,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const CardRowDivider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.lg,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.sm,
                  children: [
                    Text('色彩风格', style: context.listTitleStyle),
                    DriftlessSegmentedControl<ColorStyle>(
                      segments: _colorStyleSegments,
                      value: settings.colorStyle,
                      onChanged: (style) =>
                          onChanged(settings.copyWith(colorStyle: style)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // 2. Liquid Glass
        SectionCard(
          info: const Info(label: '液态玻璃', glyph: DriftlessGlyphs.sparkle),
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.xs,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
          child: DriftlessSegmentedControl<String>(
            segments: _glassSegments,
            value: _glassKey,
            onChanged: (key) {
              final next = switch (key) {
                'standard' => settings.copyWith(
                  liquidGlass: LiquidGlassQuality.standard,
                ),
                'ultra' => settings.copyWith(
                  liquidGlass: LiquidGlassQuality.ultra,
                ),
                _ => settings.copyWith(clearLiquidGlass: true),
              };
              onChanged(next);
            },
          ),
        ),
      ],
    );
  }
}

class _ColorSwatchButton extends StatelessWidget {
  const _ColorSwatchButton({
    required this.label,
    required this.color,
    required this.selected,
    required this.onPressed,
    this.isDynamic = false,
    this.available = true,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onPressed;
  final bool isDynamic;
  final bool available;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final foreground = ThemeData.estimateBrightnessForColor(color) ==
            Brightness.dark
        ? Colors.white
        : Colors.black;

    final borderSide = selected
        ? BorderSide(color: cs.primary, width: 2.2)
        : BorderSide(
            color: available
                ? cs.outlineVariant.opacity60
                : cs.outlineVariant.opacity38,
            width: 1,
          );

    final innerDecoration = ShapeDecoration(
      shape: AppShape.all(AppCorner.sm + 4),
      color: !available
          ? SurfaceLevel.inset.colorOf(cs)
          : isDynamic
          ? null
          : color,
      gradient: available && isDynamic
          ? LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [color, cs.tertiary, cs.secondary],
            )
          : null,
    );

    return Semantics(
      button: true,
      selected: selected,
      enabled: available,
      label: label,
      child: ElasticPress(
        maxGrowth: 6,
        child: GestureDetector(
          onTap: onPressed,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: AppSpacing.xs + 2,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Easing.standard,
                  width: 48,
                  height: 48,
                  padding: const EdgeInsets.all(3),
                  decoration: ShapeDecoration(
                    shape: AppShape.md.copyWith(side: borderSide),
                  ),
                  child: DecoratedBox(
                    decoration: innerDecoration,
                    child: Center(
                      child: selected
                          ? GlyphIcon(
                              Glyphs.check,
                              size: 18,
                              color: isDynamic ? Colors.white : foreground,
                            )
                          : isDynamic
                          ? GlyphIcon(
                              DriftlessGlyphs.sparkle,
                              size: 17,
                              fill: 1,
                              color: available
                                  ? Colors.white
                                  : cs.onSurfaceVariant,
                            )
                          : null,
                    ),
                  ),
                ),
                Text(
                  label,
                  maxLines: 1,
                  style: AppTextStyle.caption1
                      .of(context, emphasized: selected)
                      .copyWith(
                        color: !available
                            ? cs.onSurfaceVariant.opacity60
                            : selected
                            ? cs.primary
                            : cs.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
