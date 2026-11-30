import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:driftless/src/update/app_version.dart';
import 'package:driftless/src/update/update_controller.dart';
import 'package:driftless/src/update/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppVersion', () {
    test('parses tags with and without a leading v', () {
      expect(AppVersion.tryParse('v1.2.3').toString(), '1.2.3');
      expect(AppVersion.tryParse('1.2.3-rc.1+5').toString(), '1.2.3-rc.1');
      expect(AppVersion.tryParse('1.2'), isNull);
      expect(AppVersion.tryParse('latest'), isNull);
    });

    test('orders releases, pre-releases and the dev build', () {
      AppVersion v(String text) => AppVersion.tryParse(text)!;
      expect(v('1.10.0') > v('1.9.9'), isTrue);
      expect(v('1.0.0') > v('1.0.0-rc.1'), isTrue);
      expect(v('1.0.0-rc.2') > v('1.0.0-rc.1'), isTrue);
      expect(v('1.0.0-rc.10') > v('1.0.0-rc.2'), isTrue);
      expect(v('1.0.0-rc.1') > v('1.0.0-rc'), isTrue);
      expect(v('0.0.1') > v(appVersion), isTrue);
      expect(v('1.0.0') == v('v1.0.0'), isTrue);
    });
  });

  group('ReleaseInfo', () {
    Map<String, dynamic> release({List<Map<String, Object?>>? assets}) => {
      'tag_name': 'v1.2.0',
      'body': '  ## 更新\n- fix: a thing  ',
      'html_url': 'https://github.com/Yueby/driftless/releases/tag/v1.2.0',
      'assets':
          assets ??
          [
            {
              'name': 'Driftless-Setup-1.2.0.exe',
              'size': 10,
              'browser_download_url': 'https://example.test/setup.exe',
              'digest': 'sha256:ABCDEF',
            },
            {
              'name': 'Driftless-1.2.0.apk',
              'size': 20,
              'browser_download_url': 'https://example.test/app.apk',
            },
          ],
    };

    test('picks the installer for each platform and reads the digest', () {
      final info = ReleaseInfo.parse(release());
      expect(info.version.toString(), '1.2.0');
      expect(info.notes, startsWith('## 更新'));
      final windows = info.assetFor(UpdatePlatform.windows)!;
      expect(windows.name, 'Driftless-Setup-1.2.0.exe');
      expect(windows.sha256, 'abcdef');
      final android = info.assetFor(UpdatePlatform.android)!;
      expect(android.name, 'Driftless-1.2.0.apk');
      expect(android.sha256, isNull);
    });

    test('rejects an unreadable tag', () {
      expect(
        () => ReleaseInfo.parse({'tag_name': 'nightly'}),
        throwsA(isA<UpdateException>()),
      );
    });
  });

  group('UpdateService', () {
    late HttpServer server;
    late Directory temp;
    final payload = utf8.encode('installer-bytes' * 100);
    var latestBody = '';
    var latestStatus = 200;
    var downloadBytes = payload;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('driftless_update_test');
      latestStatus = 200;
      downloadBytes = payload;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        if (request.uri.path == '/latest') {
          request.response
            ..statusCode = latestStatus
            ..write(latestBody)
            ..close();
        } else {
          request.response
            ..add(downloadBytes)
            ..close();
        }
      });
    });

    tearDown(() async {
      await server.close(force: true);
      await temp.delete(recursive: true);
    });

    UpdateService service() => UpdateService(
      latestReleaseUrl: Uri.parse('http://127.0.0.1:${server.port}/latest'),
    );

    String releaseJson(String digest) => jsonEncode({
      'tag_name': 'v9.0.0',
      'body': 'notes',
      'assets': [
        {
          'name': 'Driftless-Setup-9.0.0.exe',
          'size': payload.length,
          'browser_download_url': 'http://127.0.0.1:${server.port}/file',
          'digest': digest,
        },
      ],
    });

    test('fetches the latest release', () async {
      latestBody = releaseJson('sha256:00');
      final info = await service().fetchLatest();
      expect(info.version.toString(), '9.0.0');
    });

    test('reports a missing release and server errors in words', () async {
      latestStatus = 404;
      await expectLater(
        service().fetchLatest(),
        throwsA(
          isA<UpdateException>().having((e) => e.message, 'message', contains('还没有发布')),
        ),
      );
      latestStatus = 500;
      await expectLater(
        service().fetchLatest(),
        throwsA(
          isA<UpdateException>().having((e) => e.message, 'message', contains('500')),
        ),
      );
    });

    test('downloads, verifies and reports progress', () async {
      final digest = sha256.convert(payload).toString();
      latestBody = releaseJson('sha256:$digest');
      final asset = (await service().fetchLatest()).assets.single;
      var lastReceived = 0;
      final file = await service().download(
        asset,
        temp,
        onProgress: (received, total) => lastReceived = received,
      );
      expect(await file.readAsBytes(), payload);
      expect(lastReceived, payload.length);
      expect(File('${file.path}.part').existsSync(), isFalse);
    });

    test('discards a download whose checksum does not match', () async {
      latestBody = releaseJson('sha256:${'0' * 64}');
      final asset = (await service().fetchLatest()).assets.single;
      await expectLater(
        service().download(asset, temp),
        throwsA(
          isA<UpdateException>().having((e) => e.message, 'message', contains('校验')),
        ),
      );
      expect(temp.listSync(), isEmpty);
    });

    test('refuses an asset without a checksum', () async {
      const asset = ReleaseAsset(name: 'x.exe', url: 'http://127.0.0.1/x', size: 1);
      await expectLater(
        service().download(asset, temp),
        throwsA(isA<UpdateException>()),
      );
    });
  });

  group('UpdateController', () {
    test('moves from checking to available when a newer release exists', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) {
        request.response
          ..write(
            jsonEncode({
              'tag_name': 'v2.0.0',
              'assets': [
                {
                  'name': 'Driftless-2.0.0.apk',
                  'size': 1,
                  'browser_download_url': 'https://example.test/a.apk',
                  'digest': 'sha256:00',
                },
              ],
            }),
          )
          ..close();
      });
      final url = Uri.parse('http://127.0.0.1:${server.port}/latest');
      final newer = UpdateController(
        service: UpdateService(latestReleaseUrl: url),
        current: const AppVersion(1, 0, 0),
        platform: UpdatePlatform.android,
      );
      await newer.check();
      expect(newer.stage, UpdateStage.available);
      expect(newer.hasUpdate, isTrue);

      final same = UpdateController(
        service: UpdateService(latestReleaseUrl: url),
        current: const AppVersion(2, 0, 0),
        platform: UpdatePlatform.android,
      );
      await same.check();
      expect(same.stage, UpdateStage.upToDate);

      final wrongPlatform = UpdateController(
        service: UpdateService(latestReleaseUrl: url),
        current: const AppVersion(1, 0, 0),
        platform: UpdatePlatform.windows,
      );
      await wrongPlatform.check();
      expect(wrongPlatform.stage, UpdateStage.failed);
      expect(wrongPlatform.error, contains('安装包'));
    });
  });
}
