import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'app_version.dart';

enum UpdatePlatform { windows, android }

class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The repository has no published (non-prerelease) release yet; not an error for the user.
class NoReleaseException extends UpdateException {
  const NoReleaseException() : super('还没有发布过正式版本。');
}

class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.url,
    required this.size,
    this.sha256,
  });

  final String name;
  final String url;
  final int size;

  /// Lower-case hex digest GitHub computes for every uploaded asset.
  final String? sha256;
}

class ReleaseInfo {
  const ReleaseInfo({
    required this.tag,
    required this.version,
    required this.notes,
    required this.pageUrl,
    required this.assets,
  });

  final String tag;
  final AppVersion version;
  final String notes;
  final String pageUrl;
  final List<ReleaseAsset> assets;

  static final _installerName = RegExp(
    r'^Driftless(-Setup)?-[0-9A-Za-z.\-]+\.(exe|apk)$',
  );

  /// The installer for [platform]: `Driftless-Setup-<v>.exe` on Windows, `Driftless-<v>.apk`
  /// on Android.
  ReleaseAsset? assetFor(UpdatePlatform platform) {
    bool matches(ReleaseAsset asset) {
      final name = asset.name;
      if (!_installerName.hasMatch(name)) return false;
      return switch (platform) {
        UpdatePlatform.windows =>
          name.endsWith('.exe') && name.contains('Setup'),
        UpdatePlatform.android => name.endsWith('.apk'),
      };
    }

    return assets.where(matches).firstOrNull;
  }

  /// [notes] without Markdown syntax (headings, bullets, bold, the compare link) for plain text.
  String get plainNotes {
    final lines = <String>[];
    for (final raw in notes.split('\n')) {
      var line = raw.trimRight();
      if (line.startsWith('**Full changelog**')) continue;
      if (line.startsWith('#')) {
        line = line.replaceFirst(RegExp(r'^#+\s*'), '');
      } else if (line.startsWith('- ')) {
        line = '• ${line.substring(2)}';
      }
      lines.add(line.replaceAll('**', ''));
    }
    return lines.join('\n').trim();
  }

  bool isNewerThan(AppVersion current) => version > current;

  static ReleaseInfo parse(Map<String, dynamic> json) {
    final tag = json['tag_name'];
    final version = tag is String ? AppVersion.tryParse(tag) : null;
    if (tag is! String || version == null) {
      throw const UpdateException('发布信息里的版本号无法识别。');
    }
    final assets = <ReleaseAsset>[];
    for (final item in (json['assets'] as List<dynamic>? ?? const [])) {
      if (item is! Map<String, dynamic>) continue;
      final name = item['name'];
      final url = item['browser_download_url'];
      if (name is! String ||
          url is! String ||
          !url.startsWith('$projectUrl/')) {
        continue;
      }
      final digest = item['digest'];
      assets.add(
        ReleaseAsset(
          name: name,
          url: url,
          size: (item['size'] as num?)?.toInt() ?? 0,
          sha256: digest is String && digest.startsWith('sha256:')
              ? digest.substring(7).toLowerCase()
              : null,
        ),
      );
    }
    final pageUrl = json['html_url'];
    return ReleaseInfo(
      tag: tag,
      version: version,
      notes: (json['body'] as String? ?? '').trim(),
      pageUrl: pageUrl is String && pageUrl.startsWith('$projectUrl/')
          ? pageUrl
          : '$projectUrl/releases',
      assets: assets,
    );
  }
}

/// Reads the latest GitHub release and downloads its installer.
class UpdateService {
  UpdateService({Uri? latestReleaseUrl, HttpClient Function()? clientFactory})
    : latestReleaseUrl =
          latestReleaseUrl ??
          Uri.parse(
            'https://api.github.com/repos/$projectOwner/$projectRepo/releases/latest',
          ),
      _clientFactory = clientFactory ?? HttpClient.new;

  final Uri latestReleaseUrl;
  final HttpClient Function() _clientFactory;

  HttpClient _client() => _clientFactory()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = 'Driftless/$appVersion';

  /// The newest published (non-draft, non-prerelease) release.
  Future<ReleaseInfo> fetchLatest() async {
    final client = _client();
    try {
      final request = await client
          .getUrl(latestReleaseUrl)
          .timeout(const Duration(seconds: 20));
      request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final response = await request.close().timeout(const Duration(seconds: 20));
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 20));
      if (response.statusCode == HttpStatus.notFound) {
        throw const NoReleaseException();
      }
      if (response.statusCode != HttpStatus.ok) {
        throw UpdateException('检查更新失败（HTTP ${response.statusCode}）。');
      }
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) {
        throw const UpdateException('发布信息格式不正确。');
      }
      return ReleaseInfo.parse(json);
    } on UpdateException {
      rethrow;
    } on TimeoutException {
      throw const UpdateException('连接 GitHub 超时，请检查网络。');
    } on SocketException catch (error) {
      throw UpdateException('无法连接 GitHub：${error.message}');
    } on HandshakeException {
      throw const UpdateException('与 GitHub 建立安全连接失败。');
    } on FormatException {
      throw const UpdateException('发布信息格式不正确。');
    } finally {
      client.close(force: true);
    }
  }

  /// Downloads [asset] into [directory] and returns the verified file. The file only gets its
  /// final name after its SHA-256 matches, so a partial or tampered download is never installable.
  Future<File> download(
    ReleaseAsset asset,
    Directory directory, {
    void Function(int received, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final expected = asset.sha256;
    if (expected == null) {
      throw const UpdateException('这个发布缺少校验信息，已拒绝下载。');
    }
    await directory.create(recursive: true);
    final fileName = asset.name.endsWith('.apk')
        ? 'Driftless-update.apk'
        : 'Driftless-update.exe';
    final target = File('${directory.path}${Platform.pathSeparator}$fileName');
    final partial = File('${target.path}.part');
    final client = _client();
    IOSink? sink;
    try {
      final request = await client
          .getUrl(Uri.parse(asset.url))
          .timeout(const Duration(seconds: 20));
      final response = await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode != HttpStatus.ok) {
        throw UpdateException('下载失败（HTTP ${response.statusCode}）。');
      }
      final total = asset.size > 0 ? asset.size : response.contentLength;
      sink = partial.openWrite();
      var received = 0;
      await for (final chunk in response.timeout(const Duration(seconds: 30))) {
        if (isCancelled?.call() ?? false) {
          throw const UpdateException('已取消下载。');
        }
        received += chunk.length;
        if (asset.size > 0 && received > asset.size) {
          throw const UpdateException('下载内容超过发布的安装包大小，已丢弃。');
        }
        sink.add(chunk);
        onProgress?.call(received, total);
      }
      if (asset.size > 0 && received != asset.size) {
        throw const UpdateException('下载内容不足发布的安装包大小，已丢弃。');
      }
      await sink.close();
      sink = null;
      final actual = await sha256.bind(partial.openRead()).first;
      if (actual.toString() != expected) {
        throw const UpdateException('下载内容的校验值不一致，已丢弃。');
      }
      if (await target.exists()) await target.delete();
      return await partial.rename(target.path);
    } on UpdateException {
      rethrow;
    } on TimeoutException {
      throw const UpdateException('下载超时，请重试。');
    } on SocketException catch (error) {
      throw UpdateException('下载中断：${error.message}');
    } finally {
      client.close(force: true);
      await sink?.close();
      if (await partial.exists()) {
        try {
          await partial.delete();
        } on FileSystemException {
          // A leftover .part file is overwritten by the next download.
        }
      }
    }
  }
}
