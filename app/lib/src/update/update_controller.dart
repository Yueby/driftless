import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_version.dart';
import 'platform_actions.dart';
import 'update_service.dart';

enum UpdateStage {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  downloaded,
  failed,
}

/// Holds the update state so it survives leaving and re-opening the About page.
class UpdateController extends ChangeNotifier {
  UpdateController({
    UpdateService? service,
    AppVersion? current,
    UpdatePlatform? platform,
    this._downloadDirectory,
  }) : _service = service ?? UpdateService(),
       current =
           current ?? AppVersion.tryParse(appVersion) ?? const AppVersion(0, 0, 0),
       _platform = platform ?? PlatformActions.updatePlatform;

  final UpdateService _service;
  final AppVersion current;
  final UpdatePlatform? _platform;
  final Future<Directory> Function()? _downloadDirectory;

  UpdateStage _stage = UpdateStage.idle;
  ReleaseInfo? _release;
  String? _error;
  double? _progress;
  File? _file;
  bool _cancelRequested = false;

  UpdateStage get stage => _stage;

  /// The newest release found, set once a check succeeds.
  ReleaseInfo? get release => _release;
  String? get error => _error;

  /// 0..1 while downloading, `null` when the total size is unknown.
  double? get progress => _progress;

  /// A newer release is waiting (found, downloading or downloaded).
  bool get hasUpdate => switch (_stage) {
    UpdateStage.available ||
    UpdateStage.downloading ||
    UpdateStage.downloaded => true,
    _ => false,
  };

  ReleaseAsset? get asset {
    final platform = _platform;
    return platform == null ? null : _release?.assetFor(platform);
  }

  void _set(UpdateStage stage, {String? error}) {
    _stage = stage;
    _error = error;
    notifyListeners();
  }

  Future<void> check() async {
    if (_stage == UpdateStage.checking || _stage == UpdateStage.downloading) {
      return;
    }
    _set(UpdateStage.checking);
    try {
      final release = await _service.fetchLatest();
      _release = release;
      if (!release.isNewerThan(current)) {
        _set(UpdateStage.upToDate);
      } else if (asset == null) {
        _set(UpdateStage.failed, error: '新版本 ${release.version} 还没有适合本设备的安装包。');
      } else {
        _set(UpdateStage.available);
      }
    } on NoReleaseException {
      _release = null;
      _set(UpdateStage.upToDate);
    } on UpdateException catch (error) {
      _set(UpdateStage.failed, error: error.message);
    } catch (error) {
      _set(UpdateStage.failed, error: '检查更新失败：$error');
    }
  }

  Future<void> download() async {
    final asset = this.asset;
    if (asset == null || _stage == UpdateStage.downloading) return;
    _cancelRequested = false;
    _progress = 0;
    _set(UpdateStage.downloading);
    try {
      final directory =
          await _downloadDirectory?.call() ?? Directory.systemTemp;
      _file = await _service.download(
        asset,
        directory,
        isCancelled: () => _cancelRequested,
        onProgress: (received, total) {
          _progress = total > 0 ? received / total : null;
          notifyListeners();
        },
      );
      _set(UpdateStage.downloaded);
    } on UpdateException catch (error) {
      _set(
        _cancelRequested ? UpdateStage.available : UpdateStage.failed,
        error: _cancelRequested ? null : error.message,
      );
    } catch (error) {
      _set(UpdateStage.failed, error: '下载失败：$error');
    }
  }

  void cancelDownload() => _cancelRequested = true;

  /// Starts the installer. Returns false when Android still needs the user to allow installs.
  Future<bool> install() async {
    final file = _file;
    if (file == null || _stage != UpdateStage.downloaded) return false;
    try {
      return await PlatformActions.installUpdate(file);
    } on UpdateException catch (error) {
      _set(UpdateStage.failed, error: error.message);
      return false;
    } catch (error) {
      _set(UpdateStage.failed, error: '无法启动安装：$error');
      return false;
    }
  }
}
