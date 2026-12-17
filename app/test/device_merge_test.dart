import 'package:driftless/src/rust/api.dart';
import 'package:driftless/src/ui/device_merge.dart';
import 'package:flutter_test/flutter_test.dart';

FfiUsbDevice _usb(
  String serial, {
  String model = 'Pixel 9',
  String state = 'device',
  List<String> lanIps = const [],
}) => FfiUsbDevice(serial: serial, model: model, state: state, lanIps: lanIps);

FfiDiscoveredReceiver _lan(
  String name, {
  required String host,
  int port = 19480,
  String? pubkeyB64,
  bool trusted = true,
}) => FfiDiscoveredReceiver(
  fullname: '$name._driftless._tcp.local.',
  name: name,
  host: host,
  port: port,
  fingerprint: 'FP-$name',
  pubkeyB64: pubkeyB64 ?? 'pk-$name',
  trusted: trusted,
);

void main() {
  group('mergeDevices matching', () {
    test('merges USB device and LAN receiver when lanIps contains rx.host', () {
      final usb = _usb('SER1', model: '23116PN5BC', lanIps: ['192.168.1.42']);
      final lan = _lan('我的小米手机', host: '192.168.1.42');

      final result = mergeDevices(
        usbDevices: [usb],
        discoveredReceivers: [lan],
      );

      expect(result, hasLength(1));
      expect(result.single.usb, usb);
      expect(result.single.lan, lan);
      expect(result.single.hasBoth, isTrue);
      expect(result.single.displayName(const {}), '我的小米手机');
    });

    test('falls back to usbDeviceNames match only when lanIps is empty', () {
      final usbEmptyIps = _usb('SER1', model: 'ModelA', lanIps: const []);
      final lanMatch = _lan('客厅平板', host: '192.168.1.55');

      final merged = mergeDevices(
        usbDevices: [usbEmptyIps],
        discoveredReceivers: [lanMatch],
        usbDeviceNames: const {'SER1': '客厅平板'},
      );

      expect(merged, hasLength(1));
      expect(merged.single.hasBoth, isTrue);
      expect(merged.single.usb, usbEmptyIps);
      expect(merged.single.lan, lanMatch);

      // When lanIps is non-empty and does NOT contain rx.host, must NOT merge by name.
      final usbOtherIp = _usb('SER1', model: 'ModelA', lanIps: ['10.0.0.9']);
      final separate = mergeDevices(
        usbDevices: [usbOtherIp],
        discoveredReceivers: [lanMatch],
        usbDeviceNames: const {'SER1': '客厅平板'},
      );

      expect(separate, hasLength(2));
      expect(separate[0].hasUsb && !separate[0].hasLan, isTrue);
      expect(separate[1].hasLan && !separate[1].hasUsb, isTrue);
    });

    test('primary IP match takes precedence over name fallback', () {
      final usbNoIp = _usb('SER-NO-IP', lanIps: const []);
      final usbWithIp = _usb('SER-IP', lanIps: ['192.168.1.10']);
      final lan = _lan('同名设备', host: '192.168.1.10');

      final result = mergeDevices(
        usbDevices: [usbNoIp, usbWithIp],
        discoveredReceivers: [lan],
        usbDeviceNames: const {'SER-NO-IP': '同名设备'},
      );

      expect(result, hasLength(2));
      expect(result[0].usb, usbNoIp);
      expect(result[0].lan, isNull);
      expect(result[1].usb, usbWithIp);
      expect(result[1].lan, lan);
    });

    test('enforces strict 1-to-1 matching in both directions', () {
      final usb1 = _usb('U1', lanIps: ['192.168.1.10']);
      final usb2 = _usb('U2', lanIps: ['192.168.1.10']);
      final lan1 = _lan('Phone1', host: '192.168.1.10', port: 19480);
      final lan2 = _lan('Phone2', host: '192.168.1.10', port: 19481);

      // Two receivers on same host + one USB -> only first receiver pairs.
      final oneUsb = mergeDevices(
        usbDevices: [usb1],
        discoveredReceivers: [lan1, lan2],
      );
      expect(oneUsb, hasLength(2));
      expect(oneUsb[0].usb, usb1);
      expect(oneUsb[0].lan, lan1);
      expect(oneUsb[1].usb, isNull);
      expect(oneUsb[1].lan, lan2);

      // Two USBs reporting same IP + one receiver -> only first USB pairs.
      final oneLan = mergeDevices(
        usbDevices: [usb1, usb2],
        discoveredReceivers: [lan1],
      );
      expect(oneLan, hasLength(2));
      expect(oneLan[0].usb, usb1);
      expect(oneLan[0].lan, lan1);
      expect(oneLan[1].usb, usb2);
      expect(oneLan[1].lan, isNull);
    });
  });

  group('mergeDevices ordering and active state', () {
    test('orders active first, then nearby devices in discovery order', () {
      final usbOnly1 = _usb('U-ONLY-1', lanIps: ['10.0.0.1']);
      final usbMerged1 = _usb('U-M1', lanIps: ['192.168.1.11']);
      final usbOnly2 = _usb('U-ONLY-2', lanIps: ['10.0.0.2']);
      final usbMerged2 = _usb('U-M2', lanIps: ['192.168.1.12']);

      final lanOnly1 = _lan('L-ONLY-1', host: '192.168.1.21');
      final lanMerged2 = _lan('L-M2', host: '192.168.1.12');
      final lanOnly2 = _lan('L-ONLY-2', host: '192.168.1.22');
      final lanMerged1 = _lan('L-M1', host: '192.168.1.11');

      final result = mergeDevices(
        usbDevices: [usbOnly1, usbMerged1, usbOnly2, usbMerged2],
        discoveredReceivers: [lanOnly1, lanMerged2, lanOnly2, lanMerged1],
        isSenderRunning: true,
        isUsbTransport: false,
        activeLanHost: '192.168.1.22',
        activeLanPort: 19480,
        discoveryOrder: const {
          (usb: false, id: 'pk-L-ONLY-1'): 0,
          (usb: true, id: 'U-ONLY-1'): 1,
          (usb: true, id: 'U-M1'): 2,
          (usb: true, id: 'U-ONLY-2'): 3,
          (usb: false, id: 'pk-L-M2'): 4,
          (usb: true, id: 'U-M2'): 5,
          (usb: false, id: 'pk-L-ONLY-2'): 6,
          (usb: false, id: 'pk-L-M1'): 7,
        },
      );

      expect(result.map((e) => e.lan?.name ?? e.usb!.serial).toList(), [
        'L-ONLY-2',
        'L-ONLY-1',
        'U-ONLY-1',
        'L-M1',
        'U-ONLY-2',
        'L-M2',
      ]);
      expect(result.first.activeMode, DeviceTransportMode.lan);
      expect(result.skip(1).every((e) => !e.isActive), isTrue);
    });

    test('a late USB IP match does not promote the merged device', () {
      final first = _usb('FIRST');
      final second = _usb('SECOND');
      final secondWithIps = _usb('SECOND', lanIps: ['192.168.1.50']);
      final lan = _lan('Tablet', host: '192.168.1.50');
      final before = mergeDevices(
        usbDevices: [first, second],
        discoveredReceivers: [lan],
      );
      final after = mergeDevices(
        usbDevices: [first, secondWithIps],
        discoveredReceivers: [lan],
      );
      expect(before.map((entry) => entry.usb?.serial), [
        'FIRST',
        'SECOND',
        null,
      ]);
      expect(after.map((entry) => entry.usb?.serial), ['FIRST', 'SECOND']);
      expect(after.last.lan, lan);
    });

    test('marks USB active when running over usb_tcp with matching serial', () {
      final usb = _usb('SER-ACTIVE', lanIps: ['192.168.1.50']);
      final lan = _lan('Phone', host: '192.168.1.50', pubkeyB64: 'pk-phone');

      final result = mergeDevices(
        usbDevices: [usb],
        discoveredReceivers: [lan],
        isSenderRunning: true,
        isUsbTransport: true,
        activeUsbSerial: 'SER-ACTIVE',
        expectedPeerPubkeyB64: 'pk-phone',
      );

      expect(result.single.activeMode, DeviceTransportMode.usb);
    });

    test('marks LAN active via expectedPeerPubkeyB64 or host+port', () {
      final lan1 = _lan(
        'PhoneA',
        host: '192.168.1.50',
        port: 19480,
        pubkeyB64: 'pk-a',
      );
      final lan2 = _lan(
        'PhoneB',
        host: '192.168.1.51',
        port: 19485,
        pubkeyB64: 'pk-b',
      );

      final byPubkey = mergeDevices(
        usbDevices: const [],
        discoveredReceivers: [lan1, lan2],
        isSenderRunning: true,
        isUsbTransport: false,
        expectedPeerPubkeyB64: 'pk-b',
      );
      expect(byPubkey.first.lan, lan2);
      expect(byPubkey.first.activeMode, DeviceTransportMode.lan);

      final byHostPort = mergeDevices(
        usbDevices: const [],
        discoveredReceivers: [lan1, lan2],
        isSenderRunning: true,
        isUsbTransport: false,
        activeLanHost: '192.168.1.51',
        activeLanPort: 19485,
      );
      expect(byHostPort.first.lan, lan2);
      expect(byHostPort.first.activeMode, DeviceTransportMode.lan);

      final wrongPort = mergeDevices(
        usbDevices: const [],
        discoveredReceivers: [lan2],
        isSenderRunning: true,
        isUsbTransport: false,
        activeLanHost: '192.168.1.51',
        activeLanPort: 19480,
      );
      expect(wrongPort.single.activeMode, isNull);
    });

    test('inactive when sender is not running', () {
      final usb = _usb('SER1', lanIps: ['192.168.1.10']);
      final lan = _lan('Phone', host: '192.168.1.10', pubkeyB64: 'pk-1');

      final result = mergeDevices(
        usbDevices: [usb],
        discoveredReceivers: [lan],
        isSenderRunning: false,
        isUsbTransport: true,
        activeUsbSerial: 'SER1',
        expectedPeerPubkeyB64: 'pk-1',
      );

      expect(result.single.activeMode, isNull);
    });
  });

  group('isLookalikeOfTrusted', () {
    final trusted = [
      FfiTrustedPeer(
        pubkeyB64: 'known-key',
        fingerprint: 'known-fingerprint',
        name: ' Tablet ',
        pairedAtEpochSecs: BigInt.zero,
        lastSeenEpochSecs: BigInt.zero,
      ),
    ];
    const knownHosts = {'known-key': '192.168.1.50'};

    test('compares LAN names case-insensitively after trimming', () {
      const lan = Lan(host: '192.168.1.51', port: 19480, name: ' tABLET ');
      expect(isLookalikeOfTrusted(lan, trusted), isTrue);
    });

    test('flags an unknown key at a previously trusted address', () {
      const lan = Lan(
        host: '192.168.1.50',
        port: 19480,
        name: 'Other',
        pubkeyB64: 'new-key',
      );
      expect(
        isLookalikeOfTrusted(lan, trusted, lastTrustedHosts: knownHosts),
        isTrue,
      );
    });

    test('allows a known key and unrelated candidates', () {
      const lan = Lan(
        host: '192.168.1.50',
        port: 19480,
        name: 'Tablet',
        pubkeyB64: 'known-key',
      );
      const other = Lan(host: '192.168.1.60', port: 19480, name: 'Other');
      expect(
        isLookalikeOfTrusted(lan, trusted, lastTrustedHosts: knownHosts),
        isFalse,
      );
      expect(
        isLookalikeOfTrusted(other, trusted, lastTrustedHosts: knownHosts),
        isFalse,
      );
    });

    test('never flags USB, even when its name equals a trusted peer', () {
      const usb = Usb(serial: 'SER1', port: 19480, name: 'TABLET');
      expect(isLookalikeOfTrusted(usb, trusted), isFalse);
    });
  });

  group('MergedDevice helpers & parsePeerPort', () {
    test('USB target preserves the merged port, public key and USB name', () {
      final usb = _usb('S1', model: 'Tablet model');
      final lan = _lan('Living room', host: '192.168.1.8', port: 19485);
      final merged = MergedDevice(usb: usb, lan: lan);
      final wired = merged.targetFor(DeviceTransportMode.usb, const {}) as Usb;
      expect(wired.port, 19485);
      expect(wired.pubkeyB64, lan.pubkeyB64);
      expect(wired.name, 'Tablet model');

      final usbOnly = MergedDevice(
        usb: usb,
      ).targetFor(DeviceTransportMode.usb, const {'S1': 'Learned name'}) as Usb;
      expect(usbOnly.port, 19480);
      expect(usbOnly.pubkeyB64, isNull);
      expect(usbOnly.name, 'Learned name');
    });

    test('displayName falls back from lan.name to usbDeviceNames to model', () {
      final usb = _usb('S1', model: 'SM-S9280');
      final lan = _lan('我的三星', host: '192.168.1.8');

      expect(
        MergedDevice(usb: usb, lan: lan).displayName({'S1': '旧名称'}),
        '我的三星',
      );
      expect(MergedDevice(usb: usb).displayName({'S1': '自定义名'}), '自定义名');
      expect(MergedDevice(usb: usb).displayName(const {}), 'SM-S9280');
    });

    test('preferredMode picks ready USB, else LAN, else null', () {
      final readyUsb = _usb('S1', state: 'device');
      final unauthUsb = _usb('S2', state: 'unauthorized');
      final lan = _lan('Phone', host: '192.168.1.8');

      expect(
        MergedDevice(usb: readyUsb, lan: lan).preferredMode,
        DeviceTransportMode.usb,
      );
      expect(
        MergedDevice(usb: unauthUsb, lan: lan).preferredMode,
        DeviceTransportMode.lan,
      );
      expect(MergedDevice(usb: unauthUsb).preferredMode, isNull);
      expect(MergedDevice(lan: lan).preferredMode, DeviceTransportMode.lan);
    });

    test('parsePeerPort extracts port from IPv4 and IPv6 addresses', () {
      expect(parsePeerPort('192.168.1.10:19480'), 19480);
      expect(parsePeerPort('[::ffff:192.168.1.10]:19481'), 19481);
      expect(parsePeerPort('192.168.1.10'), isNull);
      expect(parsePeerPort(null), isNull);
    });
  });

  group('Android USB reverse loopback merging', () {
    final trustedOnline = _lan(
      'Studio PC',
      host: '192.168.1.10',
      pubkeyB64: 'pk-studio',
      trusted: true,
    );
    final untrustedOnline = _lan(
      'Guest PC',
      host: '192.168.1.11',
      pubkeyB64: 'pk-guest',
      trusted: false,
    );
    final offlineTrusted = FfiTrustedPeer(
      pubkeyB64: 'pk-offline',
      fingerprint: '1122-3344',
      name: 'Workstation',
      pairedAtEpochSecs: BigInt.zero,
      lastSeenEpochSecs: BigInt.zero,
    );

    test(
      'adds USB transport to trusted LAN devices and surfaces offline trusted peers when reverse USB is ready',
      () {
        final merged = mergeDevices(
          usbDevices: const [],
          discoveredReceivers: [trustedOnline, untrustedOnline],
          trustedPeers: [offlineTrusted],
          usbReverseAvailable: true,
        );

        expect(merged, hasLength(3));
        expect(merged[0].lan, trustedOnline);
        expect(merged[0].hasBoth, isTrue);
        expect(merged[0].isUsbReady, isTrue);
        final usbTarget = merged[0].targetFor(DeviceTransportMode.usb, const {});
        expect(usbTarget, isA<UsbLoopback>());
        expect((usbTarget as UsbLoopback).pubkeyB64, 'pk-studio');

        expect(merged[1].lan, untrustedOnline);
        expect(merged[1].hasUsb, isFalse);
        expect(merged[1].hasBoth, isFalse);

        expect(merged[2].lan, isNull);
        expect(merged[2].hasUsb, isTrue);
        expect(merged[2].isUsbReady, isTrue);
        expect(merged[2].displayName(const {}), 'Workstation');
        expect(merged[2].stableKey, 'pk-offline');
      },
    );

    test('marks active USB loopback device by expectedPeerPubkeyB64', () {
      final merged = mergeDevices(
        usbDevices: const [],
        discoveredReceivers: [trustedOnline],
        trustedPeers: [offlineTrusted],
        usbReverseAvailable: false,
        isSenderRunning: true,
        isUsbTransport: true,
        expectedPeerPubkeyB64: 'pk-offline',
      );

      expect(merged.first.pubkeyB64, 'pk-offline');
      expect(merged.first.activeMode, DeviceTransportMode.usb);
      expect(merged.first.isUsbReady, isTrue);
    });
  });
}
