import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Controls the Windows runner's custom-framed window.
final class WindowControls {
  WindowControls._(this._isSupported) {
    if (_isSupported) {
      unawaited(_initializeMaximized());
    }
  }

  @visibleForTesting
  WindowControls.forTesting({required bool isSupported}) : this._(isSupported);

  static final WindowControls instance = WindowControls._(isSupported);

  static bool get isSupported =>
      Platform.isWindows && !Platform.environment.containsKey('FLUTTER_TEST');

  static const _channel = MethodChannel('com.driftless.app/window');

  final bool _isSupported;
  final _maximized = ValueNotifier(false);

  ValueListenable<bool> get maximized => _maximized;

  Future<void> minimize() => _invoke('minimize');
  Future<void> toggleMaximize() => _invoke('toggleMaximize');
  Future<void> close() => _invoke('close');
  Future<void> startDrag() => _invoke('startDrag');

  Future<void> _invoke(String method) async {
    if (_isSupported) {
      await _channel.invokeMethod<void>(method);
    }
  }

  Future<void> _initializeMaximized() async {
    var receivedUpdate = false;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'maximizedChanged') {
        throw MissingPluginException(call.method);
      }
      final maximized = call.arguments as bool;
      receivedUpdate = true;
      _maximized.value = maximized;
    });

    final maximized = await _channel.invokeMethod<bool>('isMaximized');
    if (!receivedUpdate) {
      _maximized.value = maximized ?? false;
    }
  }
}
