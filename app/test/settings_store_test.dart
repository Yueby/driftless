import 'package:driftless/src/rust/api.dart';
import 'package:driftless/src/settings_store.dart';
import 'package:driftless/src/ui/appearance_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

void main() {
  test('hydrate keeps defaults when the engine is unavailable', () {
    final store = SettingsStore()..hydrate(isAndroid: false);
    addTearDown(store.dispose);

    expect(store.deviceNameController.text, isEmpty);
    expect(store.defaultRole, isEmpty);
    expect(store.autoEnterRole, isFalse);
    expect(store.effectiveRole(false), 'send');
    expect(store.effectiveRole(true), 'receive');
    expect(store.autoReconnect, isTrue);
    expect(store.closeToTray, isTrue);
    expect(store.launchAtStartup, isFalse);
    expect(store.pauseOnNoisy, isTrue);
    expect(store.multiDevicePolicy, 'reject_busy');
    expect(store.stopOnAudioDeviceEnabled, isFalse);
    expect(store.stopOnAudioDeviceMode, 'any');
    expect(store.stopOnAudioDevices, isEmpty);
    expect(store.receiverPort.text, '19480');
    expect(store.targetBufferMs, 24.0);
    expect(store.adaptiveJitter, isTrue);
    expect(store.captureMode, 'process_loopback');
    expect(store.sampleFormat, 'f32');
    expect(store.redundancyMode, 'auto');
    expect(store.selectedDeviceId, isNull);
    // Persisting without an engine must not throw either.
    store.persist(const AppearanceSettings());
  });

  test('toFfi and applySaved round-trip every field', () {
    final source = SettingsStore()
      ..deviceNameController.text = '  Desk  '
      ..defaultRole = 'receive'
      ..autoEnterRole = true
      ..autoReconnect = false
      ..muteLocalOnStream = true
      ..closeToTray = false
      ..launchAtStartup = true
      ..pauseOnNoisy = false
      ..preferredPeerPubkey = 'pk'
      ..multiDevicePolicy = 'preempt_trusted'
      ..stopOnAudioDeviceEnabled = true
      ..stopOnAudioDeviceMode = 'default_only'
      ..stopOnAudioDevices = [
        const FfiStoredAudioDevice(
          deviceId: '{0.0.0.00000000}.{usb-dac}',
          name: 'USB DAC Headphones',
        ),
        const FfiStoredAudioDevice(
          deviceId: '{0.0.0.00000000}.{bt-wh}',
          name: 'WH-1000XM5 Stereo',
        ),
      ]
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
    expect(ffi.stopOnAudioDeviceEnabled, isTrue);
    expect(ffi.stopOnAudioDeviceMode, 'default_only');
    expect(ffi.stopOnAudioDevices, hasLength(2));
    expect(ffi.themeMode, 'dark');
    expect(ffi.useSystemAccent, isFalse);

    final target = SettingsStore()..applySaved(ffi);
    addTearDown(target.dispose);
    expect(target.deviceNameController.text, 'Desk');
    expect(target.defaultRole, 'receive');
    expect(target.autoEnterRole, isTrue);
    expect(target.effectiveRole(false), 'receive');
    expect(target.autoReconnect, isFalse);
    expect(target.muteLocalOnStream, isTrue);
    expect(target.closeToTray, isFalse);
    expect(target.launchAtStartup, isTrue);
    expect(target.pauseOnNoisy, isFalse);
    expect(target.preferredPeerPubkey, 'pk');
    expect(target.multiDevicePolicy, 'preempt_trusted');
    expect(target.stopOnAudioDeviceEnabled, isTrue);
    expect(target.stopOnAudioDeviceMode, 'default_only');
    expect(target.stopOnAudioDevices, [
      const FfiStoredAudioDevice(
        deviceId: '{0.0.0.00000000}.{usb-dac}',
        name: 'USB DAC Headphones',
      ),
      const FfiStoredAudioDevice(
        deviceId: '{0.0.0.00000000}.{bt-wh}',
        name: 'WH-1000XM5 Stereo',
      ),
    ]);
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
      ..stopOnAudioDeviceMode = 'invalid_mode'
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
    expect(target.stopOnAudioDeviceMode, 'any');
    expect(target.receiverPort.text, '19480');
    expect(target.targetBufferMs, 24.0);
    expect(target.captureMode, 'process_loopback');
    expect(target.sampleFormat, 'f32');
    expect(target.redundancyMode, 'auto');
  });

  test('resolveRole and canAutoEnter enforce platform defaults and Android send consent', () {
    expect(SettingsStore.resolveRole('', isAndroid: false), 'send');
    expect(SettingsStore.resolveRole('', isAndroid: true), 'receive');
    expect(SettingsStore.resolveRole('receive', isAndroid: false), 'receive');
    expect(SettingsStore.resolveRole('send', isAndroid: true), 'send');
    expect(SettingsStore.resolveRole('unknown', isAndroid: false), 'send');

    expect(
      SettingsStore.canAutoEnter(isAndroid: false, defaultRole: ''),
      isTrue,
    );
    expect(
      SettingsStore.canAutoEnter(isAndroid: false, defaultRole: 'send'),
      isTrue,
    );
    expect(
      SettingsStore.canAutoEnter(isAndroid: false, defaultRole: 'receive'),
      isTrue,
    );
    expect(
      SettingsStore.canAutoEnter(isAndroid: true, defaultRole: ''),
      isTrue,
    );
    expect(
      SettingsStore.canAutoEnter(isAndroid: true, defaultRole: 'receive'),
      isTrue,
    );
    expect(
      SettingsStore.canAutoEnter(isAndroid: true, defaultRole: 'send'),
      isFalse,
    );
  });

  test('validateReceiverPort and persistence reject reserved USB port 19482', () {
    expect(
      SettingsStore.validateReceiverPort('19482'),
      '19482 被 USB 通道保留，请换一个端口',
    );
    expect(SettingsStore.validateReceiverPort('19480'), isNull);
    expect(SettingsStore.validateReceiverPort('0'), isNotNull);
    expect(SettingsStore.validateReceiverPort('70000'), isNotNull);

    final store = SettingsStore()..receiverPort.text = '19482';
    addTearDown(store.dispose);
    final ffi = store.toFfi(const AppearanceSettings());
    expect(ffi.receiverPort, SettingsStore.defaultReceiverPort);

    final loaded = SettingsStore();
    addTearDown(loaded.dispose);
    loaded.applySaved(
      FfiAppSettings(
        deviceName: ffi.deviceName,
        defaultRole: ffi.defaultRole,
        autoEnterRole: ffi.autoEnterRole,
        autoReconnect: ffi.autoReconnect,
        muteLocalOnStream: ffi.muteLocalOnStream,
        closeToTray: ffi.closeToTray,
        launchAtStartup: ffi.launchAtStartup,
        pauseOnNoisy: ffi.pauseOnNoisy,
        preferredPeerPubkey: ffi.preferredPeerPubkey,
        multiDevicePolicy: ffi.multiDevicePolicy,
        receiverPort: 19482,
        targetBufferMs: ffi.targetBufferMs,
        adaptiveJitter: ffi.adaptiveJitter,
        tryExclusive: ffi.tryExclusive,
        captureMode: ffi.captureMode,
        selectedDeviceId: ffi.selectedDeviceId,
        sampleFormat: ffi.sampleFormat,
        redundancyMode: ffi.redundancyMode,
        themeMode: ffi.themeMode,
        useSystemAccent: ffi.useSystemAccent,
        seedColorArgb: ffi.seedColorArgb,
        colorStyle: ffi.colorStyle,
        liquidGlassQuality: ffi.liquidGlassQuality,
      ),
    );
    expect(loaded.receiverPort.text, '19480');
  });
}
