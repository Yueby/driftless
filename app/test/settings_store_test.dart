import 'package:driftless/src/settings_store.dart';
import 'package:driftless/src/ui/appearance_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

void main() {
  test('hydrate keeps defaults when the engine is unavailable', () {
    final store = SettingsStore()..hydrate(isAndroid: false);
    addTearDown(store.dispose);

    expect(store.deviceNameController.text, isEmpty);
    expect(store.autoConnectTrusted, isFalse);
    expect(store.autoReconnect, isTrue);
    expect(store.closeToTray, isTrue);
    expect(store.launchAtStartup, isFalse);
    expect(store.pauseOnNoisy, isTrue);
    expect(store.multiDevicePolicy, 'reject_busy');
    expect(store.receiverPort.text, '19480');
    expect(store.targetBufferMs, 24.0);
    expect(store.adaptiveJitter, isTrue);
    expect(store.captureMode, 'process_loopback');
    expect(store.sampleFormat, 's24');
    expect(store.redundancyMode, 'auto');
    expect(store.selectedDeviceId, isNull);
    // Persisting without an engine must not throw either.
    store.persist(const AppearanceSettings());
  });

  test('toFfi and applySaved round-trip every field', () {
    final source = SettingsStore()
      ..deviceNameController.text = '  Desk  '
      ..autoConnectTrusted = true
      ..autoStartReceiverOnLaunch = true
      ..autoReconnect = false
      ..muteLocalOnStream = true
      ..closeToTray = false
      ..launchAtStartup = true
      ..pauseOnNoisy = false
      ..preferredPeerPubkey = 'pk'
      ..multiDevicePolicy = 'preempt_trusted'
      ..receiverPort.text = ' 20000 '
      ..targetBufferMs = 40
      ..adaptiveJitter = false
      ..receiverTryExclusive = true
      ..captureMode = 'endpoint_loopback'
      ..sampleFormat = 'f32'
      ..redundancyMode = 'off'
      ..selectedDeviceId = 'dev';
    addTearDown(source.dispose);

    const appearance = AppearanceSettings(
      themeMode: ThemeMode.dark,
      useDynamicColor: false,
    );
    final ffi = source.toFfi(appearance);
    expect(ffi.deviceName, 'Desk');
    expect(ffi.receiverPort, 20000);
    expect(ffi.themeMode, 'dark');
    expect(ffi.useSystemAccent, isFalse);

    final target = SettingsStore()..applySaved(ffi);
    addTearDown(target.dispose);
    expect(target.deviceNameController.text, 'Desk');
    expect(target.autoConnectTrusted, isTrue);
    expect(target.autoStartReceiverOnLaunch, isTrue);
    expect(target.autoReconnect, isFalse);
    expect(target.muteLocalOnStream, isTrue);
    expect(target.closeToTray, isFalse);
    expect(target.launchAtStartup, isTrue);
    expect(target.pauseOnNoisy, isFalse);
    expect(target.preferredPeerPubkey, 'pk');
    expect(target.multiDevicePolicy, 'preempt_trusted');
    expect(target.receiverPort.text, '20000');
    expect(target.targetBufferMs, 40);
    expect(target.adaptiveJitter, isFalse);
    expect(target.receiverTryExclusive, isTrue);
    expect(target.captureMode, 'endpoint_loopback');
    expect(target.sampleFormat, 'f32');
    expect(target.redundancyMode, 'off');
    expect(target.selectedDeviceId, 'dev');
  });

  test('invalid or empty saved values fall back to defaults', () {
    final source = SettingsStore()
      ..preferredPeerPubkey = ''
      ..multiDevicePolicy = ''
      ..receiverPort.text = 'abc'
      ..targetBufferMs = 0
      ..captureMode = ''
      ..sampleFormat = ''
      ..redundancyMode = '';
    addTearDown(source.dispose);

    final ffi = source.toFfi(const AppearanceSettings());
    expect(ffi.receiverPort, SettingsStore.defaultReceiverPort);

    final target = SettingsStore()..applySaved(ffi);
    addTearDown(target.dispose);
    expect(target.preferredPeerPubkey, isNull);
    expect(target.multiDevicePolicy, 'reject_busy');
    expect(target.receiverPort.text, '19480');
    expect(target.targetBufferMs, 24.0);
    expect(target.captureMode, 'process_loopback');
    expect(target.sampleFormat, 's24');
    expect(target.redundancyMode, 'auto');
  });
}
