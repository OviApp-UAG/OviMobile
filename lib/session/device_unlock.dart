import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'session_protection_ports.dart';

/// Uses the device's enrolled PIN, pattern or password on Android.
final class DeviceUnlock implements SystemActivityUnlockProvider {
  const DeviceUnlock();

  static const _channel = MethodChannel('com.oviapp.ovimobile/local_unlock');

  @override
  bool get isAvailable => Platform.isAndroid;

  @override
  Future<LocalUnlockResult> unlock() async {
    if (!isAvailable) return LocalUnlockResult.unavailable;
    try {
      final reply = await _channel.invokeMethod<String>(
        'confirmDeviceCredential',
      );
      return switch (reply) {
        'unlocked' => LocalUnlockResult.unlocked,
        'cancelled' => LocalUnlockResult.cancelled,
        'failed' => LocalUnlockResult.failed,
        _ => LocalUnlockResult.unavailable,
      };
    } on PlatformException catch (error) {
      if (kDebugMode) debugPrint('OviLocalUnlock: ${error.code}');
      return LocalUnlockResult.unavailable;
    } on MissingPluginException {
      if (kDebugMode) debugPrint('OviLocalUnlock: platform channel missing');
      return LocalUnlockResult.unavailable;
    }
  }
}
