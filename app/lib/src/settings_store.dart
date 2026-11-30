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

  final deviceNameController = TextEditingController();
  bool autoConnectTrusted = false;
  bool autoStartReceiverOnLaunch = false;
  bool autoReconnect = true;
  bool muteLocalOnStream = false;
  bool closeToTray = true;
  bool launchAtStartup = false;
  bool pauseOnNoisy = true;
  String? preferredPeerPubkey;
  String multiDevicePolicy = 'reject_busy';

  // Receiver
  final receiverPort = TextEditingController(
    text: defaultReceiverPort.toString(),
  );
  double targetBufferMs = 24.0;
  bool adaptiveJitter = true;
  bool receiverTryExclusive = false;

  // Sender
  String captureMode = 'process_loopback';
  String sampleFormat = 's24';
  String redundancyMode = 'auto';
  String? selectedDeviceId;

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
    autoConnectTrusted = saved.autoConnectTrusted;
    autoStartReceiverOnLaunch = saved.autoStartReceiverOnLaunch;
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
    multiDevicePolicy = saved.multiDevicePolicy.isNotEmpty
        ? saved.multiDevicePolicy
        : 'reject_busy';
    if (saved.receiverPort >= 1 && saved.receiverPort <= 65535) {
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
    final port = (parsedPort != null && parsedPort >= 1 && parsedPort <= 65535)
        ? parsedPort
        : defaultReceiverPort;
    return FfiAppSettings(
      deviceName: deviceNameController.text.trim(),
      autoConnectTrusted: autoConnectTrusted,
      autoStartReceiverOnLaunch: autoStartReceiverOnLaunch,
      autoReconnect: autoReconnect,
      muteLocalOnStream: muteLocalOnStream,
      closeToTray: closeToTray,
      launchAtStartup: launchAtStartup,
      pauseOnNoisy: pauseOnNoisy,
      preferredPeerPubkey: preferredPeerPubkey,
      multiDevicePolicy: multiDevicePolicy,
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
