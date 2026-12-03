import '../rust/api.dart';

/// Selectable connection transport for a physical receiver device.
enum DeviceTransportMode { usb, lan }

sealed class SenderTarget {
  const SenderTarget({required this.port, required this.name});

  final int port;
  final String name;
}

final class Lan extends SenderTarget {
  const Lan({
    required this.host,
    required super.port,
    this.pubkeyB64,
    required super.name,
  });

  factory Lan.fromReceiver(FfiDiscoveredReceiver receiver) => Lan(
    host: receiver.host,
    port: receiver.port,
    pubkeyB64: receiver.pubkeyB64,
    name: receiver.name,
  );

  final String host;
  final String? pubkeyB64;
}

final class Usb extends SenderTarget {
  const Usb({
    required this.serial,
    required super.port,
    required super.name,
    this.pubkeyB64,
  });

  final String serial;
  final String? pubkeyB64;
}

/// Trusted target reached over Android's `adb reverse` USB loopback route
/// (`127.0.0.1:19482`).
final class UsbLoopback extends SenderTarget {
  const UsbLoopback({
    required this.pubkeyB64,
    required super.port,
    required super.name,
  });

  final String pubkeyB64;
}

String normalizedDeviceName(String name) => name.trim().toLowerCase();

/// Whether an untrusted LAN receiver passes itself off as an already trusted one (same name or
/// same last-known address, different key). USB is a physical cable, so it can't be spoofed
/// this way and never counts as a look-alike.
bool isLookalikeOfTrusted(
  SenderTarget candidate,
  List<FfiTrustedPeer> trustedPeers, {
  Map<String, String> lastTrustedHosts = const {},
}) {
  if (candidate is! Lan ||
      trustedPeers.any((peer) => peer.pubkeyB64 == candidate.pubkeyB64)) {
    return false;
  }

  final name = normalizedDeviceName(candidate.name);
  final host = candidate.host.trim().toLowerCase();
  return trustedPeers.any((peer) {
    final lastHost = lastTrustedHosts[peer.pubkeyB64];
    return (name.isNotEmpty && name == normalizedDeviceName(peer.name)) ||
        (lastHost != null && host == lastHost.trim().toLowerCase());
  });
}

/// A single physical receiver device, unified across USB (adb / adb reverse)
/// and LAN (mDNS) discovery so the user switches modes on one device instead of
/// seeing two.
class MergedDevice {
  const MergedDevice({
    this.usb,
    this.lan,
    this.usbLoopbackPeer,
    this.usbLoopbackReady = false,
    this.activeMode,
  }) : assert(usb != null || lan != null || usbLoopbackPeer != null);

  final FfiUsbDevice? usb;
  final FfiDiscoveredReceiver? lan;

  /// Trusted peer surfaced over Android's `adb reverse` USB loopback route
  /// (`127.0.0.1:19482`), either merged with a LAN receiver or standalone when
  /// offline on Wi-Fi.
  final FfiTrustedPeer? usbLoopbackPeer;

  /// Whether Android's `adb reverse` USB loopback route is currently ready
  /// (or actively streaming) for this trusted device.
  final bool usbLoopbackReady;

  /// Currently active transport for this device while the sender is running,
  /// or `null` if this device is not the active stream target.
  final DeviceTransportMode? activeMode;

  bool get hasUsb => usb != null || usbLoopbackReady;
  bool get hasLan => lan != null;
  bool get hasBoth => hasUsb && hasLan;
  bool get isUsbReady =>
      (usb != null && usb!.state == 'device') || usbLoopbackReady;
  bool get isActive => activeMode != null;

  String? get pubkeyB64 {
    final lanKey = lan?.pubkeyB64;
    if (lanKey != null && lanKey.isNotEmpty) return lanKey;
    final peerKey = usbLoopbackPeer?.pubkeyB64;
    if (peerKey != null && peerKey.isNotEmpty) return peerKey;
    return null;
  }

  String get stableKey {
    if (usb case final device?) return device.serial;
    if (lan case final rx?) {
      return rx.pubkeyB64.isNotEmpty ? rx.pubkeyB64 : '${rx.host}:${rx.port}';
    }
    return usbLoopbackPeer!.pubkeyB64;
  }

  SenderTarget targetFor(
    DeviceTransportMode mode,
    Map<String, String> usbDeviceNames,
  ) => switch (mode) {
    DeviceTransportMode.usb =>
      usb != null
          ? Usb(
              serial: usb!.serial,
              port: lan?.port ?? 19480,
              name: _usbName(usb!, usbDeviceNames),
              pubkeyB64: lan?.pubkeyB64,
            )
          : UsbLoopback(
              pubkeyB64: pubkeyB64!,
              port: lan?.port ?? 19480,
              name: displayName(usbDeviceNames),
            ),
    DeviceTransportMode.lan => Lan.fromReceiver(lan!),
  };

  /// Preferred mode when tapping the device row body:
  /// wired USB if attached and authorized (`state == 'device'`) or loopback
  /// ready, else LAN.
  DeviceTransportMode? get preferredMode {
    if (isUsbReady) return DeviceTransportMode.usb;
    if (hasLan) return DeviceTransportMode.lan;
    return null;
  }

  /// Display title following priority:
  /// receiver-configured LAN name -> learned USB handshake name -> adb model ->
  /// trusted peer name / fingerprint -> LAN host.
  String displayName(Map<String, String> usbDeviceNames) {
    final lanName = lan?.name.trim();
    if (lanName != null && lanName.isNotEmpty) return lanName;
    if (usb case final device?) return _usbName(device, usbDeviceNames);
    final peerName = usbLoopbackPeer?.name.trim();
    if (peerName != null && peerName.isNotEmpty) return peerName;
    final fp = usbLoopbackPeer?.fingerprint.trim();
    if (fp != null && fp.isNotEmpty) return fp;
    return lan?.host ?? '已信任设备';
  }

  static String _usbName(
    FfiUsbDevice device,
    Map<String, String> usbDeviceNames,
  ) {
    final learned = usbDeviceNames[device.serial]?.trim();
    if (learned != null && learned.isNotEmpty) return learned;
    final model = device.model.trim();
    return model.isEmpty ? device.serial : model;
  }
}

/// Extracts the numeric port from a `host:port` or `[ipv6]:port` peer address.
int? parsePeerPort(String? peer) {
  if (peer == null || peer.isEmpty) return null;
  final trimmed = peer.trim();
  if (trimmed.startsWith('[')) {
    final close = trimmed.indexOf(']');
    if (close < 0 || close + 2 > trimmed.length || trimmed[close + 1] != ':') {
      return null;
    }
    return int.tryParse(trimmed.substring(close + 2));
  }
  final lastColon = trimmed.lastIndexOf(':');
  if (lastColon <= 0 || trimmed.indexOf(':') != lastColon) return null;
  return int.tryParse(trimmed.substring(lastColon + 1));
}

/// Merges USB devices and LAN-discovered receivers into one entry per physical
/// device.
///
/// Matching rule (strictly 1-to-1):
/// 1. Primary: `usb.lanIps.contains(rx.host)`.
/// 2. Fallback (only when `usb.lanIps` is empty): `usbDeviceNames[usb.serial] == rx.name`.
///
/// Active connections come first. Other entries retain their discovery order.
/// An entry inherits the earliest position of its transports when they merge.
List<MergedDevice> mergeDevices({
  required List<FfiUsbDevice> usbDevices,
  required List<FfiDiscoveredReceiver> discoveredReceivers,
  Map<String, String> usbDeviceNames = const {},
  List<FfiTrustedPeer> trustedPeers = const [],
  bool usbReverseAvailable = false,
  bool isSenderRunning = false,
  bool isUsbTransport = false,
  String? activeUsbSerial,
  String? activeLanHost,
  int? activeLanPort,
  String? expectedPeerPubkeyB64,
  Map<({bool usb, String id}), int> discoveryOrder = const {},
}) {
  final matchedRxForUsb = List<int?>.filled(usbDevices.length, null);
  final claimedRx = List<bool>.filled(discoveredReceivers.length, false);
  final trustedByPubkey = <String, FfiTrustedPeer>{
    for (final peer in trustedPeers)
      if (peer.pubkeyB64.isNotEmpty) peer.pubkeyB64: peer,
  };
  final seenPubkeys = <String>{};

  // Pass 1: primary IP match (`usb.lanIps.contains(rx.host)`).
  for (var u = 0; u < usbDevices.length; u++) {
    final ips = usbDevices[u].lanIps;
    if (ips.isEmpty) continue;
    for (var r = 0; r < discoveredReceivers.length; r++) {
      if (claimedRx[r]) continue;
      if (ips.contains(discoveredReceivers[r].host)) {
        matchedRxForUsb[u] = r;
        claimedRx[r] = true;
        break;
      }
    }
  }

  // Pass 2: name fallback only for USB devices whose `lanIps` is still empty.
  for (var u = 0; u < usbDevices.length; u++) {
    if (matchedRxForUsb[u] != null) continue;
    final usb = usbDevices[u];
    if (usb.lanIps.isNotEmpty) continue;
    final knownName = usbDeviceNames[usb.serial];
    if (knownName == null || knownName.isEmpty) continue;
    for (var r = 0; r < discoveredReceivers.length; r++) {
      if (claimedRx[r]) continue;
      if (discoveredReceivers[r].name == knownName) {
        matchedRxForUsb[u] = r;
        claimedRx[r] = true;
        break;
      }
    }
  }

  DeviceTransportMode? resolveActive(
    FfiUsbDevice? usb,
    FfiDiscoveredReceiver? lan,
    FfiTrustedPeer? usbLoopbackPeer,
    bool usbLoopbackReady,
  ) {
    if (!isSenderRunning) return null;
    if (isUsbTransport) {
      if (usb != null &&
          activeUsbSerial != null &&
          activeUsbSerial == usb.serial) {
        return DeviceTransportMode.usb;
      }
      if (usb == null &&
          usbLoopbackReady &&
          expectedPeerPubkeyB64 != null &&
          expectedPeerPubkeyB64.isNotEmpty) {
        final key = (lan != null && lan.pubkeyB64.isNotEmpty)
            ? lan.pubkeyB64
            : usbLoopbackPeer?.pubkeyB64;
        if (key == expectedPeerPubkeyB64) {
          return DeviceTransportMode.usb;
        }
      }
      return null;
    }
    if (lan == null) return null;
    final pubkeyMatch =
        expectedPeerPubkeyB64 != null &&
        expectedPeerPubkeyB64.isNotEmpty &&
        expectedPeerPubkeyB64 == lan.pubkeyB64;
    final hostMatch =
        (expectedPeerPubkeyB64 == null || expectedPeerPubkeyB64.isEmpty) &&
        activeLanHost != null &&
        activeLanHost.isNotEmpty &&
        activeLanHost == lan.host &&
        (activeLanPort == null || activeLanPort == lan.port);
    return (pubkeyMatch || hostMatch) ? DeviceTransportMode.lan : null;
  }

  final active = <MergedDevice>[];
  final nearby = <MergedDevice>[];

  void addEntry(
    FfiUsbDevice? usb,
    FfiDiscoveredReceiver? lan, {
    FfiTrustedPeer? usbLoopbackPeer,
    bool usbLoopbackReady = false,
  }) {
    final entry = MergedDevice(
      usb: usb,
      lan: lan,
      usbLoopbackPeer: usbLoopbackPeer,
      usbLoopbackReady: usbLoopbackReady,
      activeMode: resolveActive(usb, lan, usbLoopbackPeer, usbLoopbackReady),
    );
    if (entry.isActive) {
      active.add(entry);
    } else {
      nearby.add(entry);
    }
  }

  for (var u = 0; u < usbDevices.length; u++) {
    final r = matchedRxForUsb[u];
    final rx = r != null ? discoveredReceivers[r] : null;
    if (rx != null && rx.pubkeyB64.isNotEmpty) {
      seenPubkeys.add(rx.pubkeyB64);
    }
    addEntry(usbDevices[u], rx);
  }
  for (var r = 0; r < discoveredReceivers.length; r++) {
    if (!claimedRx[r]) {
      final rx = discoveredReceivers[r];
      final key = rx.pubkeyB64;
      if (key.isNotEmpty) seenPubkeys.add(key);
      final trustedPeer = key.isNotEmpty ? trustedByPubkey[key] : null;
      final isTrusted = rx.trusted || trustedPeer != null;
      final activeLoopback =
          isSenderRunning &&
          isUsbTransport &&
          activeUsbSerial == null &&
          key.isNotEmpty &&
          expectedPeerPubkeyB64 == key;
      final loopbackReady =
          (usbReverseAvailable && isTrusted && key.isNotEmpty) ||
          activeLoopback;
      addEntry(
        null,
        rx,
        usbLoopbackPeer: trustedPeer,
        usbLoopbackReady: loopbackReady,
      );
    }
  }
  for (final peer in trustedPeers) {
    final key = peer.pubkeyB64;
    if (key.isEmpty || seenPubkeys.contains(key)) continue;
    final activeLoopback =
        isSenderRunning &&
        isUsbTransport &&
        activeUsbSerial == null &&
        expectedPeerPubkeyB64 == key;
    if (!usbReverseAvailable && !activeLoopback) continue;
    seenPubkeys.add(key);
    addEntry(null, null, usbLoopbackPeer: peer, usbLoopbackReady: true);
  }

  int? firstSeen(MergedDevice entry) {
    final usb = entry.usb;
    final lan = entry.lan;
    final usbOrder = usb == null
        ? null
        : discoveryOrder[(usb: true, id: usb.serial)];
    final lanId = lan?.pubkeyB64 ?? entry.usbLoopbackPeer?.pubkeyB64;
    final lanOrder = lanId == null
        ? null
        : discoveryOrder[(usb: false, id: lanId)];
    if (usbOrder == null) return lanOrder;
    if (lanOrder == null) return usbOrder;
    return usbOrder < lanOrder ? usbOrder : lanOrder;
  }

  final ranked = nearby.indexed.toList();
  ranked.sort((a, b) {
    final end = discoveryOrder.length;
    final order = (firstSeen(a.$2) ?? end).compareTo(firstSeen(b.$2) ?? end);
    return order == 0 ? a.$1.compareTo(b.$1) : order;
  });
  return [...active, for (final (_, entry) in ranked) entry];
}
