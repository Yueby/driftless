import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// Shared formatting, IPv6-mapped IPv4 peer parsing, and tabular typography
/// helpers for Driftless.
abstract final class DriftlessFormat {
  static const _tabularFeatures = [FontFeature.tabularFigures()];

  static const bufferSegments = <(double, String)>[
    (8.0, '8 ms'),
    (16.0, '16 ms'),
    (24.0, '24 ms'),
    (40.0, '40 ms'),
  ];

  static String megabytes(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  static String receiverDisplayPort(String text) {
    final trimmed = text.trim();
    return trimmed.isEmpty ? '19480' : trimmed;
  }

  static double nearestBufferPreset(double targetBufferMs) {
    var best = bufferSegments.first.$1;
    for (final (preset, _) in bufferSegments.skip(1)) {
      if ((targetBufferMs - preset).abs() < (targetBufferMs - best).abs()) {
        best = preset;
      }
    }
    return best;
  }

  static Future<void> copyText(BuildContext context, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    BannerHost.maybeOf(context)?.show('已复制 $text', level: BannerLevel.success);
  }

  static TextStyle tabular(TextStyle base) =>
      base.copyWith(fontFeatures: _tabularFeatures);

  static TextStyle mono(TextStyle base) => base.copyWith(
    fontFamily: 'monospace',
    fontFamilyFallback: const ['Cascadia Mono', 'Consolas', 'Roboto Mono'],
    fontFeatures: _tabularFeatures,
  );

  /// Cleanly parses peer socket addresses including IPv6-mapped IPv4:
  /// `[::ffff:192.168.31.215]:54321` -> `192.168.31.215`
  /// `192.168.31.215:19480` -> `192.168.31.215`
  static String? parsePeerHost(String? peer) {
    if (peer == null || peer.isEmpty) return null;
    var host = peer.trim();
    if (host.startsWith('[')) {
      final close = host.indexOf(']');
      if (close > 1) {
        host = host.substring(1, close);
      }
    } else {
      final lastColon = host.lastIndexOf(':');
      if (lastColon > 0 && host.indexOf(':') == lastColon) {
        host = host.substring(0, lastColon);
      }
    }
    if (host.toLowerCase().startsWith('::ffff:')) {
      host = host.substring(7);
    }
    return host.isEmpty ? null : host;
  }

  /// Prioritizes LAN subnets (`192.168.x.x`, `10.x.x.x`, `172.x.x.x`) first.
  static List<String> orderLocalIps(List<String> ips) {
    if (ips.isEmpty) return const [];
    int priority(String ip) {
      if (ip.startsWith('192.168.')) return 0;
      if (ip.startsWith('10.')) return 1;
      if (ip.startsWith('172.')) return 2;
      return 3;
    }

    return [...ips]..sort((a, b) {
      final cmp = priority(a).compareTo(priority(b));
      return cmp != 0 ? cmp : a.compareTo(b);
    });
  }

  static String sampleRate(int hz) {
    if (hz <= 0) return '—';
    final khz = hz / 1000.0;
    final decimals = hz % 1000 == 0 ? 0 : (hz % 100 == 0 ? 1 : 2);
    return '${khz.toStringAsFixed(decimals)} kHz';
  }

  static String ratePair(int src, int dst) {
    if (src <= 0 && dst <= 0) return '—';
    if (src > 0 && dst > 0 && src != dst) {
      return '${sampleRate(src)} → ${sampleRate(dst)}';
    }
    return sampleRate(src > 0 ? src : dst);
  }

  static String wireFormatShort(String wire) {
    final lower = wire.toLowerCase();
    if (lower.contains('24')) return '24-bit';
    if (lower.contains('32') || lower.contains('f32')) return '32-bit';
    if (lower.contains('16')) return '16-bit';
    if (wire.isEmpty || wire == '—') return '—';
    return wire;
  }

  /// True when a sender connect failed because nothing is accepting sessions on
  /// the other side yet (receiver not started, or an adb forward whose device
  /// port has no listener, which closes right after accepting).
  static bool isReceiverNotReadyError(String message) {
    final text = message.toLowerCase();
    return text.contains('control connection closed') ||
        text.contains('connection refused') ||
        text.contains('os error 10061') ||
        message.contains('积极拒绝');
  }

  static String captureModeLabel(String? mode, {bool isAndroid = false}) =>
      switch (mode) {
        'android_playback' || 'AndroidPlayback' => '本机声音',
        'process_loopback' || 'ProcessLoopback' => '系统内录',
        'endpoint_loopback' || 'EndpointLoopback' => '声卡端点',
        'test_tone' || 'TestTone' => '测试音',
        _ => isAndroid ? '本机声音' : '系统内录',
      };

  static String redundancyModeLabel(String? mode) => switch (mode) {
    'off' => '关闭',
    'always' => '开启',
    'auto' => '自动',
    _ => '自动',
  };

  static String ms(double value, {required bool active, int decimals = 1}) {
    if (!active || !value.isFinite) return '—';
    return value.toStringAsFixed(decimals);
  }

  static String signedPpm(double value, {required bool active}) {
    if (!active || !value.isFinite) return '—';
    final rounded = value.round();
    if (rounded == 0) return '0';
    return rounded > 0 ? '+$rounded' : '$rounded';
  }

  static String dbfs(double value, {required bool active}) {
    if (!active || !value.isFinite || value <= -95.0) return '—';
    return value.toStringAsFixed(1);
  }

  /// Maps `-60..0 dBFS` into `0..60` height for smooth sparkline rendering.
  static double dbfsToChartHeight(double value, {required bool active}) {
    if (!active || !value.isFinite || value <= -60.0) return 0.0;
    return (value + 60.0).clamp(0.0, 60.0);
  }

  static String count(BigInt value) {
    final n = value.toInt();
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(2)}M';
    if (n >= 10000) return '${(n / 1000).toStringAsFixed(1)}k';
    return value.toString();
  }
}
