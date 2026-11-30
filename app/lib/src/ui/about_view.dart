import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../update/app_version.dart';
import '../update/platform_actions.dart';
import '../update/update_controller.dart';
import 'format.dart';
import 'glyphs.dart';
import 'widgets.dart';

const _licenseSummary =
    'Rust 部分：MIT OR Apache-2.0\nFlutter 应用（使用 prism_ui）：GPL-3.0';

/// Version, update check and project links.
class AboutView extends StatelessWidget {
  const AboutView({
    super.key,
    required this.updates,
    required this.onInstallStarted,
  });

  final UpdateController updates;

  /// Called after the installer was launched on a platform where it replaces this process
  /// (Windows), so the app can quit and let the installer overwrite its files.
  final VoidCallback onInstallStarted;

  @override
  Widget build(BuildContext context) {
    final isMobile = ViewScope.isMobileOf(context);
    final gap = isMobile ? AppSpacing.md : AppSpacing.lg;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: gap,
        children: [
          _buildIdentity(context),
          _buildUpdateCard(context),
          _buildLinksCard(context),
        ],
      ),
    );
  }

  Widget _buildIdentity(BuildContext context) {
    final cs = context.colorScheme;
    final isDev = updates.current.preRelease == 'dev';
    return SectionCard(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        spacing: AppSpacing.sm,
        children: [
          DecoratedBox(
            decoration: ShapeDecoration(
              color: cs.primaryContainer,
              shape: AppShape.xl,
            ),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: GlyphIcon(
                DriftlessGlyphs.waveform,
                size: 40,
                color: cs.onPrimaryContainer,
              ),
            ),
          ),
          Text(
            'Driftless',
            style: AppTextStyle.pageTitle
                .of(context, emphasized: true)
                .copyWith(color: cs.onSurface),
          ),
          Text(
            '低延迟、无损的局域网音频推流',
            textAlign: TextAlign.center,
            style: AppTextStyle.footnote
                .of(context)
                .copyWith(color: cs.onSurfaceVariant),
          ),
          DriftlessChip(
            label: isDev ? '开发版 ${updates.current}' : 'v${updates.current}',
            tone: ChipTone.neutral,
          ),
        ],
      ),
    );
  }

  Widget _buildUpdateCard(BuildContext context) {
    final cs = context.colorScheme;
    final isMobile = ViewScope.isMobileOf(context);
    final release = updates.release;
    final stage = updates.stage;
    final busy =
        stage == UpdateStage.checking || stage == UpdateStage.downloading;

    final (String status, ChipTone tone) = switch (stage) {
      UpdateStage.idle => ('尚未检查', ChipTone.neutral),
      UpdateStage.checking => ('正在检查…', ChipTone.neutral),
      UpdateStage.upToDate => ('已是最新版本', ChipTone.success),
      UpdateStage.available => ('发现新版本 ${release?.version}', ChipTone.accent),
      UpdateStage.downloading => ('正在下载 ${release?.version}', ChipTone.accent),
      UpdateStage.downloaded => ('已下载 ${release?.version}', ChipTone.success),
      UpdateStage.failed => ('检查失败', ChipTone.error),
    };

    final progress = updates.progress;
    final asset = updates.asset;
    final notes = release?.notes ?? '';
    final minHeight = isMobile ? 44.0 : 38.0;

    return SectionCard(
      info: const Info(label: '检查更新', glyph: DriftlessGlyphs.refresh),
      actions: [DriftlessChip(label: status, tone: tone)],
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.md,
        children: [
          if (stage == UpdateStage.failed && updates.error != null)
            Text(
              updates.error!,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: cs.error),
            ),
          if (stage == UpdateStage.downloading)
            _ProgressBar(value: progress),
          if (updates.hasUpdate && notes.isNotEmpty) ...[
            Text(
              '更新内容',
              style: AppTextStyle.caption1
                  .of(context, emphasized: true)
                  .copyWith(color: cs.onSurfaceVariant),
            ),
            Text(
              notes,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: cs.onSurface),
            ),
          ],
          if (updates.hasUpdate && asset != null && asset.size > 0)
            Text(
              '安装包 ${DriftlessFormat.megabytes(asset.size)}',
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: cs.onSurfaceVariant),
            ),
          Row(
            spacing: AppSpacing.sm,
            children: [
              Expanded(
                child: _ActionButton(
                  label: stage == UpdateStage.checking ? '检查中…' : '检查更新',
                  minHeight: minHeight,
                  filled: !updates.hasUpdate,
                  onPressed: busy ? null : updates.check,
                ),
              ),
              if (stage == UpdateStage.available)
                Expanded(
                  child: _ActionButton(
                    label: '下载更新',
                    minHeight: minHeight,
                    filled: true,
                    onPressed: updates.download,
                  ),
                ),
              if (stage == UpdateStage.downloading)
                Expanded(
                  child: _ActionButton(
                    label: '取消下载',
                    minHeight: minHeight,
                    filled: false,
                    onPressed: updates.cancelDownload,
                  ),
                ),
              if (stage == UpdateStage.downloaded)
                Expanded(
                  child: _ActionButton(
                    label: '立即安装',
                    minHeight: minHeight,
                    filled: true,
                    onPressed: () => _install(context),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _install(BuildContext context) async {
    final started = await updates.install();
    if (!context.mounted) return;
    if (started) {
      onInstallStarted();
    } else if (updates.stage == UpdateStage.downloaded) {
      BannerHost.maybeOf(context)?.show(
        '请先允许 Driftless 安装应用，返回后再点一次「立即安装」',
        level: BannerLevel.info,
      );
    }
  }

  Widget _buildLinksCard(BuildContext context) {
    final cs = context.colorScheme;
    final minHeight = ViewScope.isMobileOf(context) ? 48.0 : 44.0;
    Widget link(String title, String subtitle, String url) => _LinkRow(
      title: title,
      subtitle: subtitle,
      minHeight: minHeight,
      onPressed: () => PlatformActions.openUrl(url),
    );
    return SectionCard(
      info: const Info(label: '项目', glyph: DriftlessGlyphs.link),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          link('项目主页', projectUrl, projectUrl),
          const CardRowDivider(),
          link('更新日志', '历代版本的发布说明', '$projectUrl/releases'),
          const CardRowDivider(),
          link('问题反馈', '在 GitHub 提交 Issue', '$projectUrl/issues'),
          const CardRowDivider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              AppSpacing.lg,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacing.xs,
              children: [
                Text('开源许可', style: context.listTitleStyle),
                Text(
                  _licenseSummary,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.title,
    required this.subtitle,
    required this.minHeight,
    required this.onPressed,
  });

  final String title;
  final String subtitle;
  final double minHeight;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs / 2,
      ),
      child: PressSurface(
        fill: const Color(0x00000000),
        shape: AppShape.md,
        minimum: BoxConstraints(minHeight: minHeight),
        onPressed: onPressed,
        child: ListRow(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: GlyphIcon(
            Glyphs.chevronForward,
            size: 18,
            color: cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.minHeight,
    required this.filled,
    required this.onPressed,
  });

  final String label;
  final double minHeight;
  final bool filled;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final fill = filled ? cs.primaryContainer : SurfaceLevel.inset.colorOf(cs);
    final foreground = filled ? cs.onPrimaryContainer : cs.onSurface;
    return Opacity(
      opacity: onPressed == null ? 0.5 : 1,
      child: ElasticPress(
        maxGrowth: 4,
        child: PressSurface(
          fill: fill,
          shape: AppShape.md,
          inkColor: foreground,
          minimum: BoxConstraints(minHeight: minHeight),
          onPressed: onPressed,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.sm,
          ),
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              style: AppTextStyle.footnote
                  .of(context, emphasized: true)
                  .copyWith(color: foreground),
            ),
          ),
        ),
      ),
    );
  }
}

/// A thin determinate bar, or an indeterminate-looking half bar when the size is unknown.
class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.value});

  final double? value;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 6,
        child: Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(color: SurfaceLevel.inset.colorOf(cs)),
            ),
            FractionallySizedBox(
              widthFactor: (value ?? 0.5).clamp(0.0, 1.0),
              child: ColoredBox(color: cs.primary),
            ),
          ],
        ),
      ),
    );
  }
}
