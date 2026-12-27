import 'dart:io';
import 'package:flutter/services.dart';

class AndroidPlatformDirs {
  final String filesDir;
  final String nativeLibDir;

  const AndroidPlatformDirs({required this.filesDir, required this.nativeLibDir});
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

/// Thin MethodChannel bridge to Android `MainActivity` + `PilotVpnService` (`009-C`).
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
    List<String> disallowedPackages = const [],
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
        'disallowedPackages': disallowedPackages,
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
