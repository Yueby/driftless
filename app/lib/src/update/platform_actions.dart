import 'dart:io';

import 'package:flutter/services.dart';

import 'update_service.dart';

/// OS-level actions the update flow needs and Flutter has no built-in for.
class PlatformActions {
  const PlatformActions._();

  static const _channel = MethodChannel('com.driftless.app/service');

  static UpdatePlatform? get updatePlatform {
    if (Platform.isWindows) return UpdatePlatform.windows;
    if (Platform.isAndroid) return UpdatePlatform.android;
    return null;
  }

  static Future<void> openUrl(String url) async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('openUrl', {'url': url});
    } else if (Platform.isWindows) {
      await Process.start('rundll32', [
        'url.dll,FileProtocolHandler',
        url,
      ], mode: ProcessStartMode.detached);
    }
  }

  /// Hands the downloaded installer to the OS.
  ///
  /// Windows: runs the Inno Setup installer silently; it closes and restarts the app itself, so
  /// the caller should quit right after this returns. Android: opens the system package
  /// installer, asking for the "install unknown apps" permission first if needed. Returns false
  /// when the user still has to grant that permission.
  static Future<bool> installUpdate(File installer) async {
    if (Platform.isWindows) {
      await Process.start(installer.path, [
        '/SILENT',
        '/NOCANCEL',
        '/CLOSEAPPLICATIONS',
        '/RESTARTAPPLICATIONS',
      ], mode: ProcessStartMode.detached);
      return true;
    }
    if (Platform.isAndroid) {
      return await _channel.invokeMethod<bool>('installApk', {
            'path': installer.path,
          }) ??
          false;
    }
    return false;
  }
}
