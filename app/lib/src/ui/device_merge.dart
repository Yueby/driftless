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
  const Usb({required this.serial, required super.port, required super.name});

  final String serial;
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

/// A single physical receiver device, unified across USB (adb) and LAN (mDNS)
/// discovery so the user switches modes on one device instead of seeing two.
class MergedDevice {
  const MergedDevice({this.usb, this.lan, this.activeMode})
    : assert(usb != null || lan != null);

  final FfiUsbDevice? usb;
  final FfiDiscoveredReceiver? lan;

  /// Currently active transport for this device while the sender is running,
  /// or `null` if this device is not the active stream target.
  final DeviceTransportMode? activeMode;

  bool get hasUsb => usb != null;
  bool get hasLan => lan != null;
  bool get hasBoth => usb != null && lan != null;
  bool get isUsbReady => usb != null && usb!.state == 'device';
  bool get isActive => activeMode != null;

  SenderTarget targetFor(
    DeviceTransportMode mode,
    Map<String, String> usbDeviceNames,
  ) => switch (mode) {
    DeviceTransportMode.usb => Usb(
      serial: usb!.serial,
      port: lan?.port ?? 19480,
      name: _usbName(usb!, usbDeviceNames),
    ),
    DeviceTransportMode.lan => Lan.fromReceiver(lan!),
  };

  /// Preferred mode when tapping the device row body:
  /// wired USB if attached and authorized (`state == 'device'`), else LAN.
  DeviceTransportMode? get preferredMode {
    if (isUsbReady) return DeviceTransportMode.usb;
    if (hasLan) return DeviceTransportMode.lan;
    return null;
  }

  /// Display title following priority:
  /// receiver-configured LAN name -> learned USB handshake name -> adb model.
  String displayName(Map<String, String> usbDeviceNames) {
    final lanName = lan?.name.trim();
    if (lanName != null && lanName.isNotEmpty) return lanName;
    if (usb case final device?) return _usbName(device, usbDeviceNames);
    return lan!.host;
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
  ) {
    if (!isSenderRunning) return null;
    if (isUsbTransport) {
      if (usb != null &&
          activeUsbSerial != null &&
          activeUsbSerial == usb.serial) {
        return DeviceTransportMode.usb;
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

  void addEntry(FfiUsbDevice? usb, FfiDiscoveredReceiver? lan) {
    final entry = MergedDevice(
      usb: usb,
      lan: lan,
      activeMode: resolveActive(usb, lan),
    );
    if (entry.isActive) {
      active.add(entry);
    } else {
      nearby.add(entry);
    }
  }

  for (var u = 0; u < usbDevices.length; u++) {
    final r = matchedRxForUsb[u];
    addEntry(usbDevices[u], r != null ? discoveredReceivers[r] : null);
  }
  for (var r = 0; r < discoveredReceivers.length; r++) {
    if (!claimedRx[r]) {
      addEntry(null, discoveredReceivers[r]);
    }
  }

  int? firstSeen(MergedDevice entry) {
    final usb = entry.usb;
    final lan = entry.lan;
    final usbOrder = usb == null
        ? null
        : discoveryOrder[(usb: true, id: usb.serial)];
    final lanOrder = lan == null
        ? null
        : discoveryOrder[(usb: false, id: lan.pubkeyB64)];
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
