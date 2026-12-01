import 'package:driftless/src/window/window_controls.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.driftless.app/window');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('dispatches window actions and tracks maximized state', () async {
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      return call.method == 'isMaximized' ? true : null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      channel.setMethodCallHandler(null);
    });

    final controls = WindowControls.forTesting(isSupported: true);
    await controls.minimize();
    await controls.toggleMaximize();
    await controls.close();
    await controls.startDrag();

    expect(methods, [
      'isMaximized',
      'minimize',
      'toggleMaximize',
      'close',
      'startDrag',
    ]);
    expect(controls.maximized.value, isTrue);

    final updates = <bool>[];
    controls.maximized.addListener(() => updates.add(controls.maximized.value));
    for (final maximized in [false, true]) {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('maximizedChanged', maximized)),
        null,
      );
    }
    expect(updates, [false, true]);
  });

  test('does not call the platform channel during flutter test', () async {
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    expect(WindowControls.isSupported, isFalse);
    final controls = WindowControls.instance;
    await controls.minimize();
    await controls.toggleMaximize();
    await controls.close();
    await controls.startDrag();

    expect(methods, isEmpty);
    expect(controls.maximized.value, isFalse);
  });
}
