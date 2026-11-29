import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import 'rust/frb_generated.dart';

const androidService = MethodChannel('com.driftless.app/service');

Future<void>? _initialization;

Future<void> initializeBridge() => _initialization ??= _initializeBridge();

Future<void> _initializeBridge() async {
  final library = switch (Platform.operatingSystem) {
    'android' => 'libdriftless_ffi.so',
    'windows' => Uri.file(
      Platform.resolvedExecutable,
      windows: true,
    ).resolve('driftless_ffi.dll').toFilePath(windows: true),
    _ => throw UnsupportedError('Driftless supports Android and Windows'),
  };
  await RustLib.init(externalLibrary: ExternalLibrary.open(library));
}

Future<List<String>> localIps() async {
  if (Platform.isAndroid) {
    return await androidService.invokeListMethod<String>('getLocalIps') ?? [];
  }
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  return interfaces
      .expand((interface) => interface.addresses)
      .map((address) => address.address)
      .toSet()
      .toList()
    ..sort();
}

Future<int?> systemAccentColorValue() async {
  if (!Platform.isAndroid) return null;
  try {
    return await androidService.invokeMethod<int>('getSystemAccentColor');
  } catch (_) {
    return null;
  }
}
