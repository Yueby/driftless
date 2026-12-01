import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../update/update_controller.dart';
import 'driftless_logo.dart';
import 'format.dart';
import 'widgets.dart';

/// Returns true while an audio stream is active or reconnecting, so a launch
/// update notice stays a passive banner instead of interrupting with a dialog.
bool isAudioSessionActiveForUpdate(String snapshotState) =>
    snapshotState == 'Sending' ||
    snapshotState == 'Reconnecting' ||
    snapshotState == 'ReceivingStreaming';

/// Opens the modal software-update dialog backed by [updates].
///
/// When the download finishes, installation is started automatically:
/// - on Windows ([closeOnInstallStarted] is `false`), [onInstallStarted] quits
///   the app so the installer can replace it;
/// - on Android ([closeOnInstallStarted] is `true`), the dialog closes once the
///   system installer opens, or stays open with a permission hint when the user
///   still needs to allow installing unknown apps.
Future<void> showUpdateDialog({
  required BuildContext context,
  required UpdateController updates,
  required VoidCallback onInstallStarted,
  required bool closeOnInstallStarted,
}) {
  return Navigator.of(context).push<void>(
    _UpdateDialogRoute(
      updates: updates,
      barrierColor: context.colorScheme.alertScrim,
      barrierLabel: UiLocalizations.of(context).close,
      onInstallStarted: onInstallStarted,
      closeOnInstallStarted: closeOnInstallStarted,
    ),
  );
}

class _UpdateDialogRoute extends PopupRoute<void>
    with AlertMotionRouteMixin<void> {
  _UpdateDialogRoute({
    required this.updates,
    required this.barrierColor,
    required this.barrierLabel,
    required this.onInstallStarted,
    required this.closeOnInstallStarted,
  });

  final UpdateController updates;
  final VoidCallback onInstallStarted;
  final bool closeOnInstallStarted;

  @override
  final Color barrierColor;

  @override
  bool get barrierDismissible => true;

  @override
  final String? barrierLabel;

  @override
  VoidCallback? get onBarrierDismiss => _handleBarrierDismiss;

  void _handleBarrierDismiss() {
    if (updates.stage == UpdateStage.downloading) return;
    navigator?.maybePop();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: SafeArea(
        child: SurfaceScope(
          level: SurfaceLevel.floatingOf(context.colorScheme),
          child: UpdateDialog(
            updates: updates,
            onInstallStarted: onInstallStarted,
            closeOnInstallStarted: closeOnInstallStarted,
          ),
        ),
      ),
    );
  }
}

/// Modal dialog that guides the user from update notice through in-place
/// download progress to automatic installation.
class UpdateDialog extends StatefulWidget {
  const UpdateDialog({
    super.key,
    required this.updates,
    required this.onInstallStarted,
    required this.closeOnInstallStarted,
  });

  final UpdateController updates;
  final VoidCallback onInstallStarted;
  final bool closeOnInstallStarted;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  late UpdateStage _previousStage;
  bool _cancelling = false;
  bool _installing = false;
  bool _needsInstallPermission = false;
  bool _autoInstallTriggered = false;

  @override
  void initState() {
    super.initState();
    _previousStage = widget.updates.stage;
    widget.updates.addListener(_onUpdatesChanged);
  }

  @override
  void didUpdateWidget(UpdateDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.updates != widget.updates) {
      oldWidget.updates.removeListener(_onUpdatesChanged);
      _previousStage = widget.updates.stage;
      widget.updates.addListener(_onUpdatesChanged);
    }
  }

  @override
  void dispose() {
    widget.updates.removeListener(_onUpdatesChanged);
    super.dispose();
  }

  void _onUpdatesChanged() {
    if (!mounted) return;
    final stage = widget.updates.stage;
    final finishedDownload =
        _previousStage == UpdateStage.downloading &&
        stage == UpdateStage.downloaded;
    _previousStage = stage;

    if (stage != UpdateStage.downloading) {
      _cancelling = false;
    }
    if (stage != UpdateStage.downloaded) {
      _needsInstallPermission = false;
    }
    if (stage == UpdateStage.downloading) {
      _autoInstallTriggered = false;
    }
    if (finishedDownload && !_autoInstallTriggered) {
      _autoInstallTriggered = true;
      unawaited(_runInstall());
    }
  }

  void _dismiss() {
    Navigator.of(context).pop();
  }

  void _startDownload() {
    unawaited(widget.updates.download());
  }

  void _cancelDownload() {
    if (_cancelling) return;
    setState(() => _cancelling = true);
    widget.updates.cancelDownload();
  }

  void _retry() {
    if (widget.updates.asset != null) {
      unawaited(widget.updates.download());
    } else {
      unawaited(widget.updates.check());
    }
  }

  Future<void> _runInstall() async {
    if (_installing) return;
    setState(() {
      _installing = true;
      _needsInstallPermission = false;
    });
    final started = await widget.updates.install();
    if (!mounted) return;
    if (started) {
      widget.onInstallStarted();
      if (widget.closeOnInstallStarted) {
        Navigator.of(context).pop();
      } else {
        setState(() => _installing = false);
      }
    } else if (widget.updates.stage == UpdateStage.downloaded) {
      setState(() {
        _installing = false;
        _needsInstallPermission = true;
      });
    } else {
      setState(() => _installing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final dark = cs.brightness == Brightness.dark;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final horizontalInset = viewportWidth < 420 ? 20.0 : 32.0;

    return ListenableBuilder(
      listenable: widget.updates,
      builder: (context, _) {
        final stage = widget.updates.stage;
        final canDismiss = stage != UpdateStage.downloading && !_installing;
        final body = _buildBody(context, stage);
        final (actions, destructive) = _buildActions(stage);

        return CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.escape): () {
              if (canDismiss) {
                Navigator.of(context).maybePop();
              }
            },
          },
          child: Focus(
            autofocus: true,
            debugLabel: 'UpdateDialogFocus',
            child: PopScope<void>(
              canPop: canDismiss,
              child: Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: horizontalInset,
                    vertical: 24,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: 280,
                      maxWidth: 400,
                    ),
                    child: Surface(
                      color: SurfaceLevel.floatingOf(cs).colorOf(cs),
                      shape: RoundedSuperellipseBorder(
                        borderRadius: AppRadius.all(AppCorner.alert),
                        side: BorderSide(
                          color: cs.outlineVariant.withValues(
                            alpha: dark ? 0.35 : 0.25,
                          ),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      elevation: 16,
                      shadowColor: cs.shadow.withValues(
                        alpha: dark ? 0.5 : 0.18,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildHeader(context, stage),
                          if (body != null)
                            Flexible(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  24,
                                  16,
                                  24,
                                  20,
                                ),
                                child: AnimatedSize(
                                  duration: const Duration(milliseconds: 220),
                                  curve: Curves.easeOutCubic,
                                  alignment: Alignment.topCenter,
                                  child: body,
                                ),
                              ),
                            )
                          else
                            const SizedBox(height: 20),
                          if (actions.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                0,
                                16,
                                16,
                              ),
                              child: AlertActions(
                                actions: actions,
                                destructive: destructive,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context, UpdateStage stage) {
    final cs = context.colorScheme;
    final release = widget.updates.release;
    final asset = widget.updates.asset;
    final hasPackageSize = asset != null && asset.size > 0;

    final String title;
    if (stage == UpdateStage.upToDate) {
      title = '已是最新版本';
    } else if (release != null) {
      title = '发现新版本 v${release.version}';
    } else {
      title = '软件更新';
    }

    final metaStyle = DriftlessFormat.tabular(
      AppTextStyle.footnote.of(context).copyWith(color: cs.onSurfaceVariant),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        spacing: 14,
        children: [
          const DriftlessLogo(size: 38),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: AppSpacing.xs,
              children: [
                Text(
                  title,
                  style: AppTextStyle.title3
                      .of(context, emphasized: true)
                      .copyWith(color: cs.onSurface, letterSpacing: -0.3),
                ),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppSpacing.sm,
                  runSpacing: 2,
                  children: [
                    Text('当前 v${widget.updates.current}', style: metaStyle),
                    if (hasPackageSize && stage != UpdateStage.upToDate)
                      Text(
                        '·  ${DriftlessFormat.megabytes(asset.size)}',
                        style: metaStyle,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget? _buildBody(BuildContext context, UpdateStage stage) {
    final cs = context.colorScheme;
    switch (stage) {
      case UpdateStage.available:
        final notes = widget.updates.release?.plainNotes ?? '';
        if (notes.isEmpty) return null;
        return DecoratedBox(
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
                Text(
                  '更新内容',
                  style: AppTextStyle.caption1
                      .of(context, emphasized: true)
                      .copyWith(color: cs.onSurfaceVariant),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: SingleChildScrollView(
                    child: Text(
                      notes,
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(color: cs.onSurface, height: 1.5),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

      case UpdateStage.downloading:
        final progress = widget.updates.progress;
        final percentLabel = progress != null
            ? '${(progress.clamp(0.0, 1.0) * 100).round()}%'
            : '正在获取…';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: AppSpacing.sm + 2,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              spacing: AppSpacing.sm,
              children: [
                Flexible(
                  child: Text(
                    _cancelling ? '正在取消下载…' : '正在下载更新…',
                    style: AppTextStyle.footnote
                        .of(context, emphasized: true)
                        .copyWith(color: cs.onSurface),
                  ),
                ),
                Text(
                  percentLabel,
                  style: DriftlessFormat.tabular(
                    AppTextStyle.footnote
                        .of(context, emphasized: true)
                        .copyWith(
                          color: progress != null
                              ? cs.primary
                              : cs.onSurfaceVariant,
                        ),
                  ),
                ),
              ],
            ),
            LinearProgressIndicator(
              value: progress?.clamp(0.0, 1.0),
              backgroundColor: SurfaceLevel.inset.colorOf(cs),
              minHeight: 6,
            ),
            Text(
              '下载完成后将自动启动安装',
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        );

      case UpdateStage.downloaded:
        if (_installing) {
          return Row(
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.sm,
            children: [
              ActivityIndicator(size: 16, color: cs.primary),
              Flexible(
                child: Text(
                  '正在启动安装程序…',
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ],
          );
        }
        if (_needsInstallPermission) {
          return Semantics(
            liveRegion: true,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: cs.primaryContainer,
                shape: AppShape.md,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm + 2,
                ),
                child: Text(
                  '请先允许 Driftless 安装应用，返回后点「立即安装」',
                  style: AppTextStyle.footnote
                      .of(context, emphasized: true)
                      .copyWith(color: cs.onPrimaryContainer, height: 1.45),
                ),
              ),
            ),
          );
        }
        return Text(
          '安装包已准备就绪，可以立即安装。',
          style: AppTextStyle.footnote
              .of(context)
              .copyWith(color: cs.onSurfaceVariant),
        );

      case UpdateStage.failed:
        final error = widget.updates.error?.trim();
        final message = error != null && error.isNotEmpty
            ? error
            : '更新失败，请稍后重试。';
        return Semantics(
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
                message,
                style: AppTextStyle.footnote
                    .of(context, emphasized: true)
                    .copyWith(color: cs.onErrorContainer, height: 1.45),
              ),
            ),
          ),
        );

      case UpdateStage.checking:
        return Row(
          mainAxisSize: MainAxisSize.min,
          spacing: AppSpacing.sm,
          children: [
            ActivityIndicator(size: 16, color: cs.primary),
            Flexible(
              child: Text(
                '正在检查更新…',
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          ],
        );

      case UpdateStage.upToDate:
      case UpdateStage.idle:
        return Text(
          '当前已是最新版本。',
          style: AppTextStyle.footnote
              .of(context)
              .copyWith(color: cs.onSurfaceVariant),
        );
    }
  }

  (List<Widget> actions, bool destructive) _buildActions(UpdateStage stage) {
    return switch (stage) {
      UpdateStage.available => (
        [
          TextButton(onPressed: _dismiss, child: const Text('稍后')),
          TextButton(onPressed: _startDownload, child: const Text('立即更新')),
        ],
        false,
      ),
      UpdateStage.downloading => (
        [
          TextButton(
            onPressed: _cancelling ? null : _cancelDownload,
            child: const Text('取消'),
          ),
        ],
        true,
      ),
      UpdateStage.downloaded => (
        [
          TextButton(
            onPressed: _installing ? null : _dismiss,
            child: const Text('稍后'),
          ),
          TextButton(
            onPressed: _installing ? null : _runInstall,
            child: const Text('立即安装'),
          ),
        ],
        false,
      ),
      UpdateStage.failed => (
        [
          TextButton(onPressed: _dismiss, child: const Text('关闭')),
          TextButton(onPressed: _retry, child: const Text('重试')),
        ],
        false,
      ),
      UpdateStage.checking => (
        [TextButton(onPressed: _dismiss, child: const Text('关闭'))],
        false,
      ),
      UpdateStage.upToDate || UpdateStage.idle => (
        [TextButton(onPressed: _dismiss, child: const Text('关闭'))],
        false,
      ),
    };
  }
}
