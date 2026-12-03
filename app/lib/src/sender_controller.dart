import 'package:flutter/services.dart';
import 'package:prism_ui/prism_ui.dart';

import 'rust/api.dart';
import 'ui/device_merge.dart';

/// Audio source selectable when Android acts as the sender.
enum ReverseAudioSource {
  testTone,
  androidPlayback;

  String get captureMode => switch (this) {
    ReverseAudioSource.testTone => 'test_tone',
    ReverseAudioSource.androidPlayback => 'android_playback',
  };

  String get label => switch (this) {
    ReverseAudioSource.testTone => '测试音',
    ReverseAudioSource.androidPlayback => '本机声音',
  };

  static ReverseAudioSource? fromCaptureMode(String? mode) => switch (mode) {
    'test_tone' || 'TestTone' => ReverseAudioSource.testTone,
    'android_playback' ||
    'AndroidPlayback' => ReverseAudioSource.androidPlayback,
    _ => null,
  };
}

typedef StartReverseAudioSender =
    Future<void> Function({
      required String targetHost,
      required int port,
      required String captureMode,
      required String sampleFormat,
      String? expectedPeerPubkeyB64,
      required String redundancyMode,
    });

typedef StartReverseLoopbackSender =
    Future<void> Function({
      required String captureMode,
      required String sampleFormat,
      required String expectedPeerPubkeyB64,
    });

typedef UsbReverseProbe = Future<bool> Function();

typedef ReverseBannerCallback =
    void Function(String message, {required BannerLevel level});

/// Target device and transport selected on Android when acting as sender.
sealed class ReverseSendTarget {
  const ReverseSendTarget();

  String get displayName;
  String get pubkeyB64;
  DeviceTransportMode get transportMode;
}

/// Discovered LAN receiver target (connects over TCP control + UDP media).
final class ReverseLanTarget extends ReverseSendTarget {
  const ReverseLanTarget(this.receiver);

  final FfiDiscoveredReceiver receiver;

  @override
  String get displayName =>
      receiver.name.isNotEmpty ? receiver.name : receiver.host;

  @override
  String get pubkeyB64 => receiver.pubkeyB64;

  @override
  DeviceTransportMode get transportMode => DeviceTransportMode.lan;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReverseLanTarget && other.receiver == receiver;

  @override
  int get hashCode => receiver.hashCode;
}

/// Trusted target connected over the `adb reverse` USB loopback route
/// (`127.0.0.1:19482`). Requires the trusted peer's public key.
final class ReverseUsbLoopbackTarget extends ReverseSendTarget {
  const ReverseUsbLoopbackTarget({
    required this.pubkeyB64,
    required this.name,
  });

  @override
  final String pubkeyB64;
  final String name;

  @override
  String get displayName => name.isNotEmpty ? name : '目标设备';

  @override
  DeviceTransportMode get transportMode => DeviceTransportMode.usb;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReverseUsbLoopbackTarget &&
          other.pubkeyB64 == pubkeyB64 &&
          other.name == name;

  @override
  int get hashCode => Object.hash(pubkeyB64, name);
}

/// Coordinates Android sender start/stop ordering, MediaProjection
/// playback-capture cleanup, and error-to-banner mapping.
class ReverseSenderController {
  ReverseSenderController({
    required this.startPlaybackCapture,
    required this.stopPlaybackCapture,
    required this.startAudioSender,
    this.startLoopbackAudioSender,
    required this.stopEngine,
    required this.onBanner,
  });

  final Future<int> Function() startPlaybackCapture;
  final Future<void> Function() stopPlaybackCapture;
  final StartReverseAudioSender startAudioSender;
  final StartReverseLoopbackSender? startLoopbackAudioSender;
  final Future<void> Function() stopEngine;
  final ReverseBannerCallback onBanner;

  bool _playbackCaptureActive = false;
  bool get playbackCaptureActive => _playbackCaptureActive;

  static const Set<String> _warningCaptureErrorCodes = {
    'PROJECTION_DENIED',
    'CAPTURE_CANCELLED',
  };

  static ({String message, BannerLevel level}) classifyCaptureError(
    Object error,
  ) {
    if (error is PlatformException) {
      final raw = error.message?.trim();
      final message = (raw != null && raw.isNotEmpty)
          ? raw
          : '无法开始采集本机声音，请重试';
      final level = _warningCaptureErrorCodes.contains(error.code)
          ? BannerLevel.warning
          : BannerLevel.error;
      return (message: message, level: level);
    }
    return (message: '无法开始采集本机声音：$error', level: BannerLevel.error);
  }

  Future<void> _releasePlaybackCapture() async {
    if (!_playbackCaptureActive) return;
    _playbackCaptureActive = false;
    try {
      await stopPlaybackCapture();
    } catch (_) {}
  }

  /// Starts sending [source] to [target] (or legacy [receiver] over LAN).
  ///
  /// For [ReverseAudioSource.androidPlayback], acquires playback capture before
  /// starting the Rust sender, and releases capture if starting the sender fails
  /// or is cancelled.
  Future<bool> start({
    ReverseSendTarget? target,
    FfiDiscoveredReceiver? receiver,
    required ReverseAudioSource source,
    required bool switching,
    String sampleFormat = 'f32',
    String redundancyMode = 'off',
    bool Function()? isCancelled,
  }) async {
    final resolvedTarget =
        target ?? (receiver != null ? ReverseLanTarget(receiver) : null);
    assert(
      resolvedTarget != null,
      'Either target or receiver must be provided',
    );
    if (resolvedTarget == null) return false;

    final name = resolvedTarget.displayName;
    if (switching) {
      try {
        await stopEngine();
      } catch (error) {
        await _releasePlaybackCapture();
        if (isCancelled?.call() ?? false) return false;
        onBanner('停止当前发送失败：$error', level: BannerLevel.error);
        return false;
      }
      await _releasePlaybackCapture();
      if (isCancelled?.call() ?? false) return false;
    }

    var startedCapture = false;
    if (source == ReverseAudioSource.androidPlayback) {
      try {
        await startPlaybackCapture();
        startedCapture = true;
        _playbackCaptureActive = true;
      } catch (error) {
        if (isCancelled?.call() ?? false) return false;
        final classified = classifyCaptureError(error);
        onBanner(classified.message, level: classified.level);
        return false;
      }
      if (isCancelled?.call() ?? false) {
        await _releasePlaybackCapture();
        return false;
      }
    }

    try {
      switch (resolvedTarget) {
        case ReverseLanTarget(:final receiver):
          await startAudioSender(
            targetHost: receiver.host,
            port: receiver.port,
            captureMode: source.captureMode,
            sampleFormat: sampleFormat,
            expectedPeerPubkeyB64: receiver.pubkeyB64.isEmpty
                ? null
                : receiver.pubkeyB64,
            redundancyMode: redundancyMode,
          );
        case ReverseUsbLoopbackTarget(:final pubkeyB64):
          final loopbackStarter = startLoopbackAudioSender;
          final key = pubkeyB64.trim();
          if (loopbackStarter == null || key.isEmpty) {
            throw StateError('USB 直连仅支持已信任设备，请先通过局域网完成配对');
          }
          await loopbackStarter(
            captureMode: source.captureMode,
            sampleFormat: sampleFormat,
            expectedPeerPubkeyB64: key,
          );
      }
      if (isCancelled?.call() ?? false) {
        if (startedCapture) {
          await _releasePlaybackCapture();
        }
        return false;
      }
      final viaUsb = resolvedTarget is ReverseUsbLoopbackTarget;
      onBanner(
        viaUsb
            ? '已通过 USB 有线连接「$name」并开始发送'
            : '已连接「$name」并开始发送',
        level: BannerLevel.success,
      );
      return true;
    } catch (error) {
      if (startedCapture) {
        await _releasePlaybackCapture();
      }
      if (isCancelled?.call() ?? false) return false;
      final prefix = resolvedTarget is ReverseUsbLoopbackTarget
          ? 'USB 连接「$name」失败'
          : (switching ? '切换至「$name」失败' : '连接「$name」失败');
      onBanner('$prefix：$error', level: BannerLevel.warning);
      return false;
    }
  }

  /// Stops an active sender (or pairing attempt). Always stops the
  /// Rust engine first, then releases Android playback capture if active.
  Future<void> stop({
    required bool cancellingPair,
    String? snapshotCaptureMode,
  }) async {
    final shouldStopCapture =
        _playbackCaptureActive ||
        ReverseAudioSource.fromCaptureMode(snapshotCaptureMode) ==
            ReverseAudioSource.androidPlayback;
    try {
      await stopEngine();
    } catch (error) {
      onBanner(
        cancellingPair ? '取消配对失败：$error' : '停止发送失败：$error',
        level: BannerLevel.error,
      );
    } finally {
      if (shouldStopCapture) {
        _playbackCaptureActive = false;
        try {
          await stopPlaybackCapture();
        } catch (_) {}
      }
    }
  }

  /// Releases playback capture and surfaces [lastError] when the Android sender
  /// terminates unexpectedly (for example, MediaProjection revoked by OS).
  Future<void> handleUnexpectedStop({
    String? lastError,
    String? previousCaptureMode,
  }) async {
    final shouldStopCapture =
        _playbackCaptureActive ||
        ReverseAudioSource.fromCaptureMode(previousCaptureMode) ==
            ReverseAudioSource.androidPlayback;
    if (shouldStopCapture) {
      _playbackCaptureActive = false;
      try {
        await stopPlaybackCapture();
      } catch (_) {}
    }
    final err = lastError?.trim();
    if (err != null && err.isNotEmpty) {
      onBanner(err, level: BannerLevel.warning);
    }
  }
}
