import 'package:flutter/widgets.dart';

import 'rust/api.dart';
import 'ui/appearance_state.dart';

/// Persisted user preferences (automation, multi-device, receiver and sender
/// options) plus their text controllers.
///
/// Plain mutable holder: the owning widget mutates fields inside its own
/// `setState` and decides when to [persist]. Appearance lives in
/// [AppearanceSettings] and is only merged in when saving.
class SettingsStore {
  static const int defaultReceiverPort = 19480;
  static const int reservedUsbReversePort = 19482;
  static const String reservedUsbReversePortMessage =
      '19482 被 USB 通道保留，请换一个端口';

  static String? validateReceiverPort(String raw) {
    final port = int.tryParse(raw.trim());
    if (port == null || port < 1 || port > 65535) {
      return '请输入 1–65535 之间的有效端口。';
    }
    if (port == reservedUsbReversePort) {
      return reservedUsbReversePortMessage;
    }
    return null;
  }

  final deviceNameController = TextEditingController();
  String defaultRole = '';
  bool autoEnterRole = false;
  bool autoReconnect = true;
  bool muteLocalOnStream = false;
  bool closeToTray = true;
  bool launchAtStartup = false;
  bool pauseOnNoisy = true;
  String? preferredPeerPubkey;
  String multiDevicePolicy = 'reject_busy';
  bool stopOnAudioDeviceEnabled = false;
  String stopOnAudioDeviceMode = 'any';
  List<FfiStoredAudioDevice> stopOnAudioDevices = [];

  // Receiver
  final receiverPort = TextEditingController(
    text: defaultReceiverPort.toString(),
  );
  double targetBufferMs = 24.0;
  bool adaptiveJitter = true;
  bool receiverTryExclusive = false;

  // Sender
  String captureMode = 'process_loopback';
  String sampleFormat = 'f32';
  String redundancyMode = 'auto';
  String? selectedDeviceId;

  static String normalizeDefaultRole(String raw) => switch (raw) {
    'send' || 'receive' => raw,
    _ => '',
  };

  static String resolveRole(String defaultRole, {required bool isAndroid}) {
    final normalized = normalizeDefaultRole(defaultRole);
    return normalized.isEmpty ? (isAndroid ? 'receive' : 'send') : normalized;
  }

  /// Android sending requires interactive system screen-capture consent each
  /// time, so it can never auto-start on launch.
  static bool canAutoEnter({
    required bool isAndroid,
    required String defaultRole,
  }) => !(isAndroid && resolveRole(defaultRole, isAndroid: true) == 'send');

  String effectiveRole(bool isAndroid) =>
      resolveRole(defaultRole, isAndroid: isAndroid);

  bool canAutoEnterRole(bool isAndroid) =>
      canAutoEnter(isAndroid: isAndroid, defaultRole: defaultRole);

  /// Loads saved settings from the engine. Failures keep the defaults. On
  /// desktop the launch-at-startup flag is read from the OS registration.
  void hydrate({required bool isAndroid}) {
    try {
      applySaved(getSettings());
    } catch (_) {}
    if (!isAndroid) {
      try {
        launchAtStartup = isLaunchAtStartupEnabled();
      } catch (_) {}
    }
  }

  /// Applies [saved] onto the current fields, validating each value.
  void applySaved(FfiAppSettings saved) {
    deviceNameController.text = saved.deviceName;
    defaultRole = switch (saved.defaultRole) {
      'send' || 'receive' => saved.defaultRole,
      _ => '',
    };
    autoEnterRole = saved.autoEnterRole;
    autoReconnect = saved.autoReconnect;
    muteLocalOnStream = saved.muteLocalOnStream;
    closeToTray = saved.closeToTray;
    launchAtStartup = saved.launchAtStartup;
    pauseOnNoisy = saved.pauseOnNoisy;
    preferredPeerPubkey =
        (saved.preferredPeerPubkey != null &&
            saved.preferredPeerPubkey!.isNotEmpty)
        ? saved.preferredPeerPubkey
        : null;
    stopOnAudioDeviceEnabled = saved.stopOnAudioDeviceEnabled;
    stopOnAudioDeviceMode = saved.stopOnAudioDeviceMode == 'default_only'
        ? 'default_only'
        : 'any';
    stopOnAudioDevices = List.of(saved.stopOnAudioDevices);
    multiDevicePolicy = saved.multiDevicePolicy.isNotEmpty
        ? saved.multiDevicePolicy
        : 'reject_busy';
    if (saved.receiverPort >= 1 &&
        saved.receiverPort <= 65535 &&
        saved.receiverPort != reservedUsbReversePort) {
      receiverPort.text = saved.receiverPort.toString();
    }
    if (saved.targetBufferMs > 0) {
      targetBufferMs = saved.targetBufferMs;
    }
    adaptiveJitter = saved.adaptiveJitter;
    receiverTryExclusive = saved.tryExclusive;
    if (saved.captureMode.isNotEmpty) {
      captureMode = saved.captureMode;
    }
    selectedDeviceId = saved.selectedDeviceId;
    if (saved.sampleFormat.isNotEmpty) {
      sampleFormat = saved.sampleFormat;
    }
    if (saved.redundancyMode.isNotEmpty) {
      redundancyMode = saved.redundancyMode;
    }
  }

  /// Builds the FFI settings record from the current fields and [appearance].
  FfiAppSettings toFfi(AppearanceSettings appearance) {
    final parsedPort = int.tryParse(receiverPort.text.trim());
    final port =
        (parsedPort != null &&
            parsedPort >= 1 &&
            parsedPort <= 65535 &&
            parsedPort != reservedUsbReversePort)
        ? parsedPort
        : defaultReceiverPort;
    return FfiAppSettings(
      deviceName: deviceNameController.text.trim(),
      defaultRole: defaultRole,
      autoEnterRole: autoEnterRole,
      autoReconnect: autoReconnect,
      muteLocalOnStream: muteLocalOnStream,
      closeToTray: closeToTray,
      launchAtStartup: launchAtStartup,
      pauseOnNoisy: pauseOnNoisy,
      preferredPeerPubkey: preferredPeerPubkey,
      multiDevicePolicy: multiDevicePolicy,
      stopOnAudioDeviceEnabled: stopOnAudioDeviceEnabled,
      stopOnAudioDeviceMode: stopOnAudioDeviceMode,
      stopOnAudioDevices: stopOnAudioDevices,
      receiverPort: port,
      targetBufferMs: targetBufferMs,
      adaptiveJitter: adaptiveJitter,
      tryExclusive: receiverTryExclusive,
      captureMode: captureMode,
      selectedDeviceId: selectedDeviceId,
      sampleFormat: sampleFormat,
      redundancyMode: redundancyMode,
      themeMode: appearance.themeModeKey,
      useSystemAccent: appearance.useDynamicColor,
      seedColorArgb: appearance.seedColorArgb,
      colorStyle: appearance.colorStyleKey,
      liquidGlassQuality: appearance.liquidGlassKey,
    );
  }

  /// Saves the current fields plus [appearance]. Errors are swallowed.
  void persist(AppearanceSettings appearance) {
    try {
      saveSettings(settings: toFfi(appearance));
    } catch (_) {}
  }

  void dispose() {
    deviceNameController.dispose();
    receiverPort.dispose();
  }
}
