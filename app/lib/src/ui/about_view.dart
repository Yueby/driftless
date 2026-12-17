import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../update/app_version.dart';
import '../update/platform_actions.dart';
import '../update/update_controller.dart';
import 'driftless_logo.dart';
import 'format.dart';
import 'glyphs.dart';
import 'widgets.dart';

/// App identity, update workflow, project links, and quiet open-source license
/// caption, built on Driftless's shared SectionCard / HeroStatusBackdrop /
/// DriftlessNavRow visual language.
class AboutView extends StatelessWidget {
  const AboutView({
    super.key,
    required this.updates,
    required this.onInstallStarted,
  });

  final UpdateController updates;

  /// Called after the installer was launched on a platform where it replaces
  /// this process (Windows), so the app can quit and let the installer
  /// overwrite its files.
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
          _buildIdentityCard(context),
          _buildUpdateCard(context),
          _buildProjectCard(context),
        ],
      ),
    );
  }

  Widget _buildIdentityCard(BuildContext context) {
    final cs = context.colorScheme;
    final isDev = updates.current.preRelease == 'dev';
    final versionLabel = isDev
        ? '开发版 v${updates.current}'
        : 'v${updates.current}';
    final surfaceLevel = context.raisedSurfaceLevel;

    return DecoratedBox(
      decoration: ShapeDecoration(
        color: surfaceLevel.colorOf(cs),
        shape: AppShape.xl,
      ),
      child: SurfaceScope(
        level: surfaceLevel,
        child: HeroStatusBackdrop(
          active: updates.hasUpdate,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              spacing: AppSpacing.lg,
              children: [
                const DriftlessLogo(size: 52),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    spacing: AppSpacing.xs,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.xs,
                        children: [
                          Text(
                            'Driftless',
                            style: AppTextStyle.title2
                                .of(context, emphasized: true)
                                .copyWith(
                                  color: cs.onSurface,
                                  letterSpacing: -0.4,
                                ),
                          ),
                          DriftlessChip(
                            label: versionLabel,
                            tone: ChipTone.neutral,
                          ),
                        ],
                      ),
                      Text(
                        '低延迟、无损的局域网音频传输',
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUpdateCard(BuildContext context) {
    final cs = context.colorScheme;
    final minHeight = ViewScope.isMobileOf(context) ? 48.0 : 44.0;
    final release = updates.release;
    final stage = updates.stage;
    final busy =
        stage == UpdateStage.checking || stage == UpdateStage.downloading;
    final progress = updates.progress;
    final asset = updates.asset;
    final notes = release?.plainNotes ?? '';
    final hasPackageSize = asset != null && asset.size > 0;

    final String? subtitle = switch (stage) {
      UpdateStage.available =>
        release != null ? '发现新版本 v${release.version}' : null,
      UpdateStage.downloading =>
        release != null ? '正在下载 v${release.version}' : null,
      UpdateStage.downloaded =>
        release != null ? '已下载 v${release.version}' : null,
      UpdateStage.failed => '点击重新检查更新',
      _ => null,
    };

    final Widget trailing = switch (stage) {
      UpdateStage.idle => const DriftlessChip(
        label: '尚未检查',
        tone: ChipTone.neutral,
        showDot: true,
      ),
      UpdateStage.checking => Row(
        mainAxisSize: MainAxisSize.min,
        spacing: AppSpacing.sm,
        children: [
          ActivityIndicator(size: 14, color: cs.onSurfaceVariant),
          const DriftlessChip(label: '正在检查…', tone: ChipTone.neutral),
        ],
      ),
      UpdateStage.upToDate => const DriftlessChip(
        label: '已是最新版本',
        tone: ChipTone.success,
        showDot: true,
      ),
      UpdateStage.available => const DriftlessChip(
        label: '可更新',
        tone: ChipTone.accent,
        showDot: true,
      ),
      UpdateStage.downloading => DriftlessChip(
        label: progress != null
            ? '${(progress.clamp(0.0, 1.0) * 100).round()}%'
            : '正在获取…',
        tone: ChipTone.accent,
        showDot: true,
      ),
      UpdateStage.downloaded => const DriftlessChip(
        label: '待安装',
        tone: ChipTone.success,
        showDot: true,
      ),
      UpdateStage.failed => const DriftlessChip(
        label: '检查失败',
        tone: ChipTone.error,
        showDot: true,
      ),
    };

    final showDetails =
        stage == UpdateStage.available ||
        stage == UpdateStage.downloading ||
        stage == UpdateStage.downloaded ||
        stage == UpdateStage.failed;

    return SectionCard(
      info: const Info(label: '软件更新', glyph: DriftlessGlyphs.refresh),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          DriftlessNavRow(
            title: '检查更新',
            subtitle: subtitle,
            trailing: trailing,
            showChevron: !busy,
            minHeight: minHeight,
            onPressed: busy ? null : updates.check,
          ),
          if (showDetails) ...[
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
                mainAxisSize: MainAxisSize.min,
                spacing: AppSpacing.md,
                children: [
                  if (stage == UpdateStage.failed && updates.error != null)
                    Semantics(
                      liveRegion: true,
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: cs.errorContainer,
                          shape: AppShape.md,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: AppSpacing.sm + 2,
                          ),
                          child: Text(
                            updates.error!,
                            style: AppTextStyle.footnote
                                .of(context, emphasized: true)
                                .copyWith(color: cs.onErrorContainer),
                          ),
                        ),
                      ),
                    ),
                  if (stage == UpdateStage.downloading)
                    LinearProgressIndicator(
                      value: progress,
                      backgroundColor: SurfaceLevel.inset.colorOf(cs),
                      minHeight: 6,
                    ),
                  if (updates.hasUpdate &&
                      (notes.isNotEmpty || hasPackageSize))
                    DecoratedBox(
                      decoration: ShapeDecoration(
                        color: SurfaceLevel.inset.colorOf(cs),
                        shape: AppShape.md,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          spacing: AppSpacing.sm,
                          children: [
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: AppSpacing.sm,
                              runSpacing: AppSpacing.xs,
                              children: [
                                if (notes.isNotEmpty)
                                  Text(
                                    '更新内容',
                                    style: AppTextStyle.caption1
                                        .of(context, emphasized: true)
                                        .copyWith(color: cs.onSurfaceVariant),
                                  ),
                                if (hasPackageSize)
                                  Text(
                                    '安装包 ${DriftlessFormat.megabytes(asset.size)}',
                                    style: DriftlessFormat.tabular(
                                      AppTextStyle.caption1
                                          .of(context)
                                          .copyWith(color: cs.onSurfaceVariant),
                                    ),
                                  ),
                              ],
                            ),
                            if (notes.isNotEmpty)
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxHeight: 220,
                                ),
                                child: SingleChildScrollView(
                                  child: SelectableText(
                                    notes,
                                    style: AppTextStyle.footnote
                                        .of(context)
                                        .copyWith(
                                          color: cs.onSurface,
                                          height: 1.5,
                                        ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (stage == UpdateStage.available ||
                      stage == UpdateStage.downloading ||
                      stage == UpdateStage.downloaded)
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
                      children: [
                        if (stage == UpdateStage.available)
                          TonalButton(
                            size: TonalButtonSize.bar,
                            glyph: DriftlessGlyphs.download,
                            label: '下载更新',
                            onPressed: updates.download,
                          ),
                        if (stage == UpdateStage.downloading)
                          // TonalButton hardcodes neutral raised surface fill;
                          // keep errorContainer styling for destructive cancel.
                          ElasticPress(
                            child: FilledButton(
                              onPressed: updates.cancelDownload,
                              style: ButtonStyle.from(
                                backgroundColor: cs.errorContainer,
                                foregroundColor: cs.onErrorContainer,
                                minimumSize: Size(
                                  0,
                                  TonalButtonSize.bar.button,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                              ),
                              child: const Text('取消下载'),
                            ),
                          ),
                        if (stage == UpdateStage.downloaded)
                          TonalButton(
                            size: TonalButtonSize.bar,
                            glyph: DriftlessGlyphs.download,
                            label: '立即安装',
                            onPressed: () => _install(context),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ],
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

  Widget _buildProjectCard(BuildContext context) {
    final cs = context.colorScheme;
    final minHeight = ViewScope.isMobileOf(context) ? 48.0 : 44.0;
    return SectionCard(
      info: const Info(label: '项目', glyph: DriftlessGlyphs.link),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          DriftlessNavRow(
            title: '项目主页',
            subtitle: projectUrl,
            minHeight: minHeight,
            onPressed: () => PlatformActions.openUrl(projectUrl),
          ),
          const CardRowDivider(),
          DriftlessNavRow(
            title: '更新日志',
            subtitle: '历代版本的发布说明',
            minHeight: minHeight,
            onPressed: () => PlatformActions.openUrl('$projectUrl/releases'),
          ),
          const CardRowDivider(),
          DriftlessNavRow(
            title: '问题反馈',
            subtitle: '在 GitHub 提交 Issue',
            minHeight: minHeight,
            onPressed: () => PlatformActions.openUrl('$projectUrl/issues'),
          ),
          const CardRowDivider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: [
                Text(
                  '开源许可 · GPL-3.0-only',
                  style: AppTextStyle.caption1
                      .of(context)
                      .copyWith(color: cs.onSurfaceVariant),
                ),
                Text(
                  '界面基于 prism_ui（GPL-3.0）',
                  style: AppTextStyle.caption1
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
