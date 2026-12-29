import 'dart:io';
import 'package:flutter/services.dart';

class AndroidPlatformDirs {
  final String filesDir;
  final String nativeLibDir;

  const AndroidPlatformDirs({required this.filesDir, required this.nativeLibDir});
}

class AndroidInstalledApp {
  final String packageName;
  final String label;
  final bool isSystem;

  const AndroidInstalledApp({
    required this.packageName,
    required this.label,
    required this.isSystem,
  });

  factory AndroidInstalledApp.fromMap(Map<dynamic, dynamic> m) => AndroidInstalledApp(
        packageName: (m['packageName'] ?? '') as String,
        label: (m['label'] ?? m['packageName'] ?? '') as String,
        isSystem: (m['isSystem'] ?? false) as bool,
      );
}

class AndroidVpnStartResult {
  final bool started;
  final int tunFd;
  final int mtu;
  final String? error;

  const AndroidVpnStartResult({
    required this.started,
    required this.tunFd,
    required this.mtu,
    this.error,
  });
}

/// Thin MethodChannel bridge to Android `MainActivity`, `PilotVpnService`,
/// `PilotQuickTileService`, and `QrScannerActivity` (`009-C` + `009-C2`).
class AndroidVpnBridge {
  static const _channel = MethodChannel('ftlnav.pilot/android_vpn');

  static Future<AndroidPlatformDirs> getPlatformDirs() async {
    if (!Platform.isAndroid) {
      return const AndroidPlatformDirs(filesDir: '', nativeLibDir: '');
    }
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getPlatformDirs');
      return AndroidPlatformDirs(
        filesDir: (res?['filesDir'] ?? '') as String,
        nativeLibDir: (res?['nativeLibDir'] ?? '') as String,
      );
    } catch (_) {
      return const AndroidPlatformDirs(filesDir: '', nativeLibDir: '');
    }
  }

  static Future<AndroidVpnStartResult> startVpn({
    int mixedPort = 17890,
    int mtu = 1500,
    String perAppMode = 'all',
    List<String> selectedPackages = const [],
    bool ipv6Enabled = false,
  }) async {
    if (!Platform.isAndroid) {
      return const AndroidVpnStartResult(
        started: false,
        tunFd: -1,
        mtu: 1500,
        error: 'Not running on Android',
      );
    }
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('startVpn', {
        'mixedPort': mixedPort,
        'mtu': mtu,
        'perAppMode': perAppMode,
        'selectedPackages': selectedPackages,
        'ipv6Enabled': ipv6Enabled,
      });
      return AndroidVpnStartResult(
        started: (res?['started'] ?? false) as bool,
        tunFd: (res?['tunFd'] ?? -1) as int,
        mtu: (res?['mtu'] ?? mtu) as int,
        error: res?['error'] as String?,
      );
    } catch (e) {
      return AndroidVpnStartResult(
        started: false,
        tunFd: -1,
        mtu: mtu,
        error: e.toString(),
      );
    }
  }

  static Future<bool> saveVpnPrefs({
    required int mixedPort,
    int mtu = 1500,
    required String perAppMode,
    required List<String> selectedPackages,
    required bool ipv6Enabled,
  }) async {
    if (!Platform.isAndroid) return true;
    try {
      final res = await _channel.invokeMethod<bool>('saveVpnPrefs', {
        'mixedPort': mixedPort,
        'mtu': mtu,
        'perAppMode': perAppMode,
        'selectedPackages': selectedPackages,
        'ipv6Enabled': ipv6Enabled,
      });
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<List<AndroidInstalledApp>> listInstalledApps() async {
    if (!Platform.isAndroid) return const [];
    try {
      final list = await _channel.invokeListMethod<dynamic>('listInstalledApps');
      if (list == null) return const [];
      return list
          .whereType<Map<dynamic, dynamic>>()
          .map(AndroidInstalledApp.fromMap)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<String?> scanQrCode() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String?>('scanQrCode');
    } catch (_) {
      return null;
    }
  }

  static Future<bool> stopVpn() async {
    if (!Platform.isAndroid) return true;
    try {
      final res = await _channel.invokeMethod<bool>('stopVpn');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> isVpnActive() async {
    if (!Platform.isAndroid) return false;
    try {
      final res = await _channel.invokeMethod<bool>('isVpnActive');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }
}
