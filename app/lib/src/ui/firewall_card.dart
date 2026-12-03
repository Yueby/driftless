import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../rust/api.dart';
import 'glyphs.dart';
import 'widgets.dart';

typedef FirewallCheckCallback = Future<FfiFirewallStatus> Function();
typedef FirewallFixCallback = Future<FfiFirewallFixResult> Function();
typedef FirewallRemoveCallback = Future<FfiFirewallFixResult> Function();

/// Returns true when [verdict] represents a Windows firewall state that may
/// block inbound Wi-Fi connections from nearby devices.
bool isFirewallVerdictBlocking(String? verdict) {
  if (verdict == null || verdict.isEmpty) return false;
  return verdict != 'ok' && verdict != 'off' && verdict != 'unsupported';
}

/// Maps Windows firewall profile identifiers (`Private`, `Public`, `Domain`)
/// to concise Chinese labels.
String localizeFirewallProfile(String profile) =>
    switch (profile.trim().toLowerCase()) {
      'private' => '专用',
      'public' => '公用',
      'domain' => '域',
      _ => profile.trim(),
    };

enum FirewallActionKind { none, checking, fixing, removing }

class FirewallNotice {
  const FirewallNotice({required this.message, required this.tone});

  final String message;
  final NoticeTone tone;
}

/// Holds Windows inbound firewall check/fix state with injectable async
/// callbacks so UI and tests stay decoupled from native COM / UAC calls.
class FirewallController extends ChangeNotifier {
  FirewallController({
    required this._checkFirewall,
    required this._fixFirewall,
    required this._removeFirewallRule,
    FfiFirewallStatus? initialStatus,
  }) : _status = initialStatus;

  FirewallCheckCallback _checkFirewall;
  FirewallFixCallback _fixFirewall;
  FirewallRemoveCallback _removeFirewallRule;

  FfiFirewallStatus? _status;
  FirewallActionKind _action = FirewallActionKind.none;
  FirewallNotice? _notice;
  bool _disposed = false;

  FfiFirewallStatus? get status => _status;
  String? get verdict => _status?.verdict;
  FirewallActionKind get action => _action;
  FirewallNotice? get notice => _notice;

  bool get isBusy => _action != FirewallActionKind.none;
  bool get isChecking => _action == FirewallActionKind.checking;
  bool get isFixing => _action == FirewallActionKind.fixing;
  bool get isRemoving => _action == FirewallActionKind.removing;

  bool get canFix {
    if (isBusy) return false;
    return switch (_status?.verdict) {
      'blocked' || 'no_allow_for_profile' || 'unknown' => true,
      _ => false,
    };
  }

  bool get canRemove => !isBusy && _status?.verdict == 'ok';

  void updateCallbacks({
    required FirewallCheckCallback checkFirewall,
    required FirewallFixCallback fixFirewall,
    required FirewallRemoveCallback removeFirewallRule,
  }) {
    _checkFirewall = checkFirewall;
    _fixFirewall = fixFirewall;
    _removeFirewallRule = removeFirewallRule;
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<FfiFirewallStatus?> check({bool clearNotice = true}) async {
    if (isBusy) return null;
    _action = FirewallActionKind.checking;
    if (clearNotice) {
      _notice = null;
    }
    _notify();
    try {
      final next = await _checkFirewall();
      if (_disposed) return null;
      _status = next;
      _action = FirewallActionKind.none;
      _notify();
      return next;
    } catch (error) {
      if (_disposed) return null;
      _action = FirewallActionKind.none;
      _notice = FirewallNotice(
        message: '检查防火墙状态失败：$error',
        tone: NoticeTone.warning,
      );
      _notify();
      return null;
    }
  }

  Future<void> fix() async {
    if (!canFix) return;
    _action = FirewallActionKind.fixing;
    _notice = null;
    _notify();
    try {
      final result = await _fixFirewall();
      if (_disposed) return;
      switch (result.outcome) {
        case 'applied':
          if (result.status case final next?) {
            _status = next;
          }
          _notice = FirewallNotice(
            message: _status?.verdict == 'ok'
                ? '已添加入站放行规则'
                : '放行规则已更新，当前状态已刷新',
            tone: NoticeTone.success,
          );
        case 'cancelled':
          _notice = const FirewallNotice(
            message: '已取消，没有做任何改动',
            tone: NoticeTone.neutral,
          );
        case 'failed':
          final detail = result.message?.trim();
          _notice = FirewallNotice(
            message: (detail != null && detail.isNotEmpty)
                ? detail
                : '添加放行规则失败，请稍后重试',
            tone: NoticeTone.warning,
          );
        default:
          final detail = result.message?.trim();
          _notice = FirewallNotice(
            message: (detail != null && detail.isNotEmpty)
                ? detail
                : '防火墙操作未完成',
            tone: NoticeTone.warning,
          );
      }
    } catch (error) {
      if (_disposed) return;
      _notice = FirewallNotice(
        message: '添加放行规则失败：$error',
        tone: NoticeTone.warning,
      );
    } finally {
      if (!_disposed) {
        _action = FirewallActionKind.none;
        _notify();
      }
    }
  }

  Future<void> remove() async {
    if (!canRemove) return;
    _action = FirewallActionKind.removing;
    _notice = null;
    _notify();
    try {
      final result = await _removeFirewallRule();
      if (_disposed) return;
      switch (result.outcome) {
        case 'removed':
          if (result.status case final next?) {
            _status = next;
          }
          _notice = FirewallNotice(
            message: _status?.verdict == 'ok'
                ? '已移除 Driftless 添加的规则；系统里仍有其他放行本程序的规则（例如首次运行时 Windows 弹窗里点了“允许”），所以仍显示已放行'
                : '已移除 Driftless 放行规则',
            tone: NoticeTone.success,
          );
        case 'cancelled':
          _notice = const FirewallNotice(
            message: '已取消，没有做任何改动',
            tone: NoticeTone.neutral,
          );
        case 'failed':
          final detail = result.message?.trim();
          _notice = FirewallNotice(
            message: (detail != null && detail.isNotEmpty)
                ? detail
                : '移除放行规则失败，请稍后重试',
            tone: NoticeTone.warning,
          );
        default:
          final detail = result.message?.trim();
          _notice = FirewallNotice(
            message: (detail != null && detail.isNotEmpty)
                ? detail
                : '防火墙操作未完成',
            tone: NoticeTone.warning,
          );
      }
    } catch (error) {
      if (_disposed) return;
      _notice = FirewallNotice(
        message: '移除放行规则失败：$error',
        tone: NoticeTone.warning,
      );
    } finally {
      if (!_disposed) {
        _action = FirewallActionKind.none;
        _notify();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Windows-only Diagnostics card showing inbound firewall status and offering
/// one-click elevated allow / remove actions without polling.
class FirewallCard extends StatefulWidget {
  const FirewallCard({
    super.key,
    this.controller,
    this.checkFirewall,
    this.fixFirewall,
    this.removeFirewallRule,
    this.initialStatus,
    this.autoCheck = true,
  }) : assert(
         controller != null ||
             (checkFirewall != null &&
                 fixFirewall != null &&
                 removeFirewallRule != null),
         'Provide either controller or all three firewall callbacks',
       );

  final FirewallController? controller;
  final FirewallCheckCallback? checkFirewall;
  final FirewallFixCallback? fixFirewall;
  final FirewallRemoveCallback? removeFirewallRule;
  final FfiFirewallStatus? initialStatus;
  final bool autoCheck;

  @override
  State<FirewallCard> createState() => _FirewallCardState();
}

class _FirewallCardState extends State<FirewallCard> {
  FirewallController? _ownedController;

  FirewallController get _controller =>
      widget.controller ?? _ownedController!;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _ownedController = FirewallController(
        checkFirewall: widget.checkFirewall!,
        fixFirewall: widget.fixFirewall!,
        removeFirewallRule: widget.removeFirewallRule!,
        initialStatus: widget.initialStatus,
      );
    }
    if (widget.autoCheck) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_controller.check());
        }
      });
    }
  }

  @override
  void didUpdateWidget(FirewallCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller == null) {
      if (_ownedController == null) {
        _ownedController = FirewallController(
          checkFirewall: widget.checkFirewall!,
          fixFirewall: widget.fixFirewall!,
          removeFirewallRule: widget.removeFirewallRule!,
          initialStatus: widget.initialStatus,
        );
      } else {
        _ownedController!.updateCallbacks(
          checkFirewall: widget.checkFirewall!,
          fixFirewall: widget.fixFirewall!,
          removeFirewallRule: widget.removeFirewallRule!,
        );
      }
    } else if (_ownedController != null) {
      _ownedController!.dispose();
      _ownedController = null;
    }
  }

  @override
  void dispose() {
    _ownedController?.dispose();
    super.dispose();
  }

  (String, StatusTone) _pillFor(FfiFirewallStatus? status) {
    if (status == null) {
      return ('检查中', StatusTone.idle);
    }
    return switch (status.verdict) {
      'ok' => ('已放行', StatusTone.active),
      'no_allow_for_profile' => ('未放行', StatusTone.waiting),
      'blocked' => ('已拦截', StatusTone.error),
      'policy_managed' => ('策略管理', StatusTone.waiting),
      'off' => ('已关闭', StatusTone.idle),
      'unknown' => ('未知', StatusTone.waiting),
      'unsupported' => ('不支持', StatusTone.idle),
      _ => ('未知', StatusTone.waiting),
    };
  }

  String _explanationFor(FfiFirewallStatus? status) {
    if (status == null) {
      return '正在检查 Windows 入站防火墙状态…';
    }
    final profileText = status.profiles.isEmpty
        ? '公用/专用'
        : status.profiles
            .map(localizeFirewallProfile)
            .where((p) => p.isNotEmpty)
            .join('/');
    return switch (status.verdict) {
      'ok' => '已放行，附近设备可以连接到本机',
      'no_allow_for_profile' => '当前网络（$profileText）没有放行 Driftless，附近设备可能连不上',
      'blocked' => 'Driftless 被防火墙明确拦截，附近设备无法通过 Wi-Fi 连接',
      'policy_managed' => '防火墙由组织策略管理，无法在这里修改',
      'off' => '防火墙已关闭，不会拦截',
      'unknown' => '无法判断（可能使用第三方防火墙），连接不上时请手动放行 Driftless',
      'unsupported' => '当前系统不支持 Windows 防火墙检查',
      _ => '无法判断（可能使用第三方防火墙），连接不上时请手动放行 Driftless',
    };
  }

  String? _helperFor(FfiFirewallStatus? status, FirewallActionKind action) {
    if (action == FirewallActionKind.fixing) {
      return '正在等待系统权限确认并应用放行规则…';
    }
    if (action == FirewallActionKind.removing) {
      return '正在等待系统权限确认并移除放行规则…';
    }
    return switch (status?.verdict) {
      'no_allow_for_profile' =>
        '点击后将弹出一次系统权限确认，仅为局域网（专用/公用）放行 Driftless。USB 有线连接不受影响。',
      'blocked' =>
        '点击后将弹出一次系统权限确认，移除拦截规则并仅为局域网放行 Driftless。USB 有线连接不受影响。',
      'unknown' =>
        '点击后将弹出一次系统权限确认，尝试添加 Windows 防火墙放行规则；也可改用 USB 有线连接。',
      'ok' => '仅移除 Driftless 添加的入站规则，操作时会弹出一次系统权限确认。',
      'policy_managed' => '如需通过 Wi-Fi 接收附近设备声音，请联系管理员放行 Driftless，或改用 USB 有线连接。',
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final isMobile = ViewScope.isMobileOf(context);
    final minTarget = isMobile ? 44.0 : 36.0;
    final buttonHeight = isMobile ? 44.0 : 40.0;

    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final status = _controller.status;
        final verdict = status?.verdict;
        final action = _controller.action;
        final busy = _controller.isBusy;
        final checking = _controller.isChecking;
        final fixing = _controller.isFixing;
        final removing = _controller.isRemoving;
        final notice = _controller.notice;

        final (pillLabel, pillTone) = _pillFor(status);
        final explanation = _explanationFor(status);
        final helper = _helperFor(status, action);

        final profiles = status?.profiles
                .map(localizeFirewallProfile)
                .where((p) => p.isNotEmpty)
                .toList() ??
            const <String>[];

        final showFixButton =
            verdict == 'blocked' ||
            verdict == 'no_allow_for_profile' ||
            verdict == 'unknown';
        final showRemoveButton = verdict == 'ok';
        final hasActionZone =
            showFixButton ||
            showRemoveButton ||
            helper != null ||
            notice != null;

        return SectionCard(
          info: const Info(label: '入站防火墙', glyph: DriftlessGlyphs.shieldLock),
          actions: [
            StatusPill(label: pillLabel, tone: pillTone),
            IconButton(
              tooltip: '重新检查',
              onPressed: busy ? null : () => unawaited(_controller.check()),
              iconSize: 18,
              style: ButtonStyle.from(
                foregroundColor: cs.onSurfaceVariant,
                minimumSize: Size.square(minTarget),
              ),
              icon: checking
                  ? ActivityIndicator(size: 16, color: cs.onSurfaceVariant)
                  : const GlyphIcon(DriftlessGlyphs.refresh, size: 18),
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  0,
                  AppSpacing.lg,
                  profiles.isEmpty ? AppSpacing.md : AppSpacing.xs,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  spacing: AppSpacing.sm,
                  children: [
                    Text(
                      explanation,
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(color: cs.onSurface, height: 1.45),
                    ),
                    if (profiles.isNotEmpty) ...[
                      const Divider(height: 1, thickness: 0.6),
                      KeyValueRow(
                        label: '当前网络',
                        trailing: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: AppSpacing.xs + 2,
                          runSpacing: AppSpacing.xs + 2,
                          children: [
                            for (final profile in profiles)
                              DriftlessChip(
                                label: profile,
                                tone: ChipTone.neutral,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (hasActionZone) ...[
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
                      if (showFixButton)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: ElasticButton(
                            enabled: !busy,
                            child: FilledButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => unawaited(_controller.fix()),
                              style: ButtonStyle.from(
                                minimumSize: Size(0, buttonHeight),
                              ),
                              icon: fixing
                                  ? ActivityIndicator(
                                      size: 16,
                                      color: cs.onPrimary,
                                    )
                                  : const GlyphIcon(
                                      DriftlessGlyphs.shieldLock,
                                      size: 18,
                                    ),
                              label: Text(fixing ? '正在放行…' : '一键放行'),
                            ),
                          ),
                        ),
                      if (showRemoveButton)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: ElasticButton(
                            enabled: !busy,
                            child: FilledButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => unawaited(_controller.remove()),
                              style: ButtonStyle.from(
                                backgroundColor: cs.secondaryContainer,
                                foregroundColor: cs.onSecondaryContainer,
                                minimumSize: Size(0, buttonHeight),
                              ),
                              icon: removing
                                  ? ActivityIndicator(
                                      size: 16,
                                      color: cs.onSecondaryContainer,
                                    )
                                  : const GlyphIcon(
                                      DriftlessGlyphs.trash,
                                      size: 16,
                                    ),
                              label: Text(removing ? '正在移除…' : '移除放行规则'),
                            ),
                          ),
                        ),
                      if (helper != null)
                        Text(
                          helper,
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(
                                color: cs.onSurfaceVariant,
                                height: 1.45,
                              ),
                        ),
                      if (notice != null)
                        Semantics(
                          liveRegion: true,
                          child: QuietNoticeBox(
                            message: notice.message,
                            tone: notice.tone,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
