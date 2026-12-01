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
      if (!url.startsWith('https://')) {
        throw const UpdateException('只能打开 https 链接。');
      }
      await Process.start('rundll32', [
        'url.dll,FileProtocolHandler',
        url,
      ], mode: ProcessStartMode.detached);
    }
  }

  static Future<Directory> getUpdateDirectory() async {
    final path = await _invokeUpdateMethod<String>('getUpdateDir');
    if (path == null || path.isEmpty) {
      throw const UpdateException('无法获取更新下载目录。');
    }
    return Directory(path);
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
      return await _invokeUpdateMethod<bool>('installApk', {
            'path': installer.path,
          }) ??
          false;
    }
    return false;
  }

  static Future<T?> _invokeUpdateMethod<T>(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (error) {
      throw UpdateException(error.message ?? '系统更新操作失败，请重试。');
    }
  }
}
