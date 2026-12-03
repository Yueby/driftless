import 'package:flutter/services.dart';

const _serviceChannel = MethodChannel('com.driftless.app/service');

/// Requests Android playback capture and returns the recording sample rate in Hz.
///
/// Throws [PlatformException] if permission is denied or capture cannot start.
Future<int> startPlaybackCapture() async {
  final rate = await _serviceChannel.invokeMethod<int>('startPlaybackCapture');
  if (rate == null || rate <= 0) {
    throw PlatformException(
      code: 'CAPTURE_START_FAILED',
      message: '无法开始采集本机声音，请重试',
    );
  }
  return rate;
}

/// Releases Android playback capture after the sender has stopped.
Future<void> stopPlaybackCapture() =>
    _serviceChannel.invokeMethod<void>('stopPlaybackCapture');
