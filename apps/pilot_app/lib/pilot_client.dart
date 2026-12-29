import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'android_vpn_bridge.dart';
import 'models.dart';

typedef _InitNative = Pointer<Void> Function(Pointer<Uint8>);
typedef _InitDart = Pointer<Void> Function(Pointer<Uint8>);

typedef _InvokeNative = Pointer<Uint8> Function(Pointer<Void>, Pointer<Uint8>);
typedef _InvokeDart = Pointer<Uint8> Function(Pointer<Void>, Pointer<Uint8>);

typedef _FreeStrNative = Void Function(Pointer<Uint8>);
typedef _FreeStrDart = void Function(Pointer<Uint8>);

typedef _ShutdownNative = Void Function(Pointer<Void>);
typedef _ShutdownDart = void Function(Pointer<Void>);

typedef _AllocNative = Pointer<Uint8> Function(IntPtr);
typedef _AllocDart = Pointer<Uint8> Function(int);

typedef _FreeBytesNative = Void Function(Pointer<Uint8>, IntPtr);
typedef _FreeBytesDart = void Function(Pointer<Uint8>, int);

typedef _VersionNative = Pointer<Uint8> Function();
typedef _VersionDart = Pointer<Uint8> Function();

/// Background worker isolate entry point that owns the `DynamicLibrary` and
/// executes `pilot_ffi_invoke` off the Flutter UI thread with zero per-call spawn cost.
void _ffiWorkerMain(SendPort mainSendPort) {
  final rx = ReceivePort();
  mainSendPort.send(rx.sendPort);

  DynamicLibrary? lib;
  Pointer<Void> handle = nullptr;
  _InvokeDart? invokeFn;
  _FreeStrDart? freeStrFn;
  _ShutdownDart? shutdownFn;
  _AllocDart? allocFn;
  _FreeBytesDart? freeBytesFn;

  (Pointer<Uint8>, int) toNativeUtf8(String s) {
    final bytes = utf8.encode(s);
    final totalLen = bytes.length + 1;
    final ptr = allocFn!(totalLen);
    final list = ptr.asTypedList(totalLen);
    list.setRange(0, bytes.length, bytes);
    list[bytes.length] = 0;
    return (ptr, totalLen);
  }

  String fromNativeUtf8(Pointer<Uint8> ptr) {
    if (ptr == nullptr) return '';
    var len = 0;
    while (ptr[len] != 0) {
      len++;
    }
    return utf8.decode(ptr.asTypedList(len), allowMalformed: true);
  }

  rx.listen((dynamic message) {
    if (message is! Map) return;
    final op = message['op'] as String;
    final reply = message['reply'] as SendPort;

    try {
      if (op == 'init') {
        final libPath = message['libPath'] as String;
        final dataDir = message['dataDir'] as String? ?? '';
        lib = DynamicLibrary.open(libPath);
        final initFn = lib!.lookupFunction<_InitNative, _InitDart>('pilot_ffi_init');
        invokeFn = lib!.lookupFunction<_InvokeNative, _InvokeDart>('pilot_ffi_invoke');
        freeStrFn = lib!.lookupFunction<_FreeStrNative, _FreeStrDart>('pilot_ffi_free_string');
        shutdownFn = lib!.lookupFunction<_ShutdownNative, _ShutdownDart>('pilot_ffi_shutdown');
        allocFn = lib!.lookupFunction<_AllocNative, _AllocDart>('pilot_ffi_alloc');
        freeBytesFn = lib!.lookupFunction<_FreeBytesNative, _FreeBytesDart>('pilot_ffi_free_bytes');
        final verFn = lib!.lookupFunction<_VersionNative, _VersionDart>('pilot_ffi_version');

        Pointer<Uint8> dirPtr = nullptr;
        var dirLen = 0;
        if (dataDir.isNotEmpty) {
          final encoded = toNativeUtf8(dataDir);
          dirPtr = encoded.$1;
          dirLen = encoded.$2;
        }
        try {
          handle = initFn(dirPtr);
        } finally {
          if (dirPtr != nullptr) freeBytesFn!(dirPtr, dirLen);
        }
        if (handle == nullptr) {
          reply.send({'ok': false, 'error': 'pilot_ffi_init returned null handle'});
          return;
        }
        final version = fromNativeUtf8(verFn());
        reply.send({'ok': true, 'version': version});
      } else if (op == 'invoke') {
        if (handle == nullptr || invokeFn == null) {
          reply.send({'ok': false, 'error': 'FFI runtime not initialized'});
          return;
        }
        final reqJson = message['payload'] as String;
        final encoded = toNativeUtf8(reqJson);
        final reqPtr = encoded.$1;
        final reqLen = encoded.$2;
        Pointer<Uint8> respPtr = nullptr;
        try {
          respPtr = invokeFn!(handle, reqPtr);
          final respStr = fromNativeUtf8(respPtr);
          reply.send({'ok': true, 'raw': respStr});
        } finally {
          freeBytesFn!(reqPtr, reqLen);
          if (respPtr != nullptr) freeStrFn!(respPtr);
        }
      } else if (op == 'shutdown') {
        if (handle != nullptr && shutdownFn != null) {
          shutdownFn!(handle);
          handle = nullptr;
        }
        reply.send({'ok': true});
        rx.close();
      }
    } catch (e) {
      reply.send({'ok': false, 'error': e.toString()});
    }
  });
}

/// Zero-dependency in-process Rust FFI client (ADR-0012).
///
/// Replaces the legacy secondary `pilot-daemon.exe` HTTP process with direct
/// `dart:ffi` invocation into `pilot_core_ffi.dll` (Windows) or `libpilot_core_ffi.so`
/// (Android), backed by a single persistent Dart worker Isolate for non-blocking 120Hz UI.
class PilotFfiClient {
  Isolate? _worker;
  SendPort? _workerSendPort;
  String? _ffiVersion;
  bool _started = false;

  String? get ffiVersion => _ffiVersion;
  bool get isStarted => _started;

  static String _resolveLibraryPath() {
    if (Platform.isAndroid) {
      return 'libpilot_core_ffi.so';
    }
    if (Platform.isLinux) {
      return 'libpilot_core_ffi.so';
    }
    if (Platform.isMacOS) {
      return 'libpilot_core_ffi.dylib';
    }
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final sep = Platform.pathSeparator;
    final candidates = [
      '$exeDir${sep}pilot_core_ffi.dll',
      '$exeDir${sep}sidecars${sep}pilot_core_ffi.dll',
      '${Directory.current.path}${sep}pilot_core_ffi.dll',
      '${Directory.current.path}${sep}..${sep}..${sep}target${sep}release${sep}pilot_core_ffi.dll',
    ];
    for (final c in candidates) {
      if (File(c).existsSync()) return c;
    }
    return 'pilot_core_ffi.dll';
  }

  Future<void> start({String? dataDirOverride}) async {
    if (_started) return;

    String? effectiveDataDir = dataDirOverride ?? Platform.environment['FTLNAV_PILOT_DATA_DIR'];
    String? androidMihomoBin;
    if (Platform.isAndroid) {
      final dirs = await AndroidVpnBridge.getPlatformDirs();
      if ((effectiveDataDir == null || effectiveDataDir.isEmpty) && dirs.filesDir.isNotEmpty) {
        effectiveDataDir = '${dirs.filesDir}/pilot_data';
      }
      if (dirs.nativeLibDir.isNotEmpty) {
        androidMihomoBin = '${dirs.nativeLibDir}/libmihomo.so';
      }
    }

    final readyPort = ReceivePort();
    _worker = await Isolate.spawn(_ffiWorkerMain, readyPort.sendPort, debugName: 'pilot-ffi-worker');
    _workerSendPort = await readyPort.first as SendPort;
    readyPort.close();

    final reply = ReceivePort();
    _workerSendPort!.send({
      'op': 'init',
      'libPath': _resolveLibraryPath(),
      'dataDir': effectiveDataDir ?? '',
      'reply': reply.sendPort,
    });
    final res = await reply.first as Map;
    reply.close();
    if (res['ok'] != true) {
      _worker?.kill(priority: Isolate.immediate);
      _worker = null;
      _workerSendPort = null;
      throw StateError('Failed to initialize pilot-core FFI: ${res['error']}');
    }
    _ffiVersion = res['version'] as String?;
    _started = true;

    if (androidMihomoBin != null && androidMihomoBin.isNotEmpty) {
      await setMihomoBinaryPath(androidMihomoBin).catchError((_) {});
    }
  }

  Future<void> shutdown() async {
    if (!_started || _workerSendPort == null) return;
    _started = false;
    try {
      final reply = ReceivePort();
      _workerSendPort!.send({'op': 'shutdown', 'reply': reply.sendPort});
      await reply.first.timeout(const Duration(seconds: 3));
      reply.close();
    } catch (_) {}
    _worker?.kill(priority: Isolate.immediate);
    _worker = null;
    _workerSendPort = null;
  }

  Future<dynamic> _call(String command, [Map<String, dynamic>? args]) async {
    if (!_started || _workerSendPort == null) {
      throw StateError('PilotFfiClient not started');
    }
    final payload = <String, dynamic>{'command': command};
    if (args != null) payload.addAll(args);

    final reply = ReceivePort();
    _workerSendPort!.send({
      'op': 'invoke',
      'payload': jsonEncode(payload),
      'reply': reply.sendPort,
    });
    final res = await reply.first as Map;
    reply.close();
    if (res['ok'] != true) {
      throw Exception(res['error']?.toString() ?? 'FFI transport error');
    }
    final decoded = jsonDecode(res['raw'] as String) as Map<String, dynamic>;
    if (decoded['ok'] != true) {
      throw Exception(decoded['error']?.toString() ?? 'FFI command failed: $command');
    }
    return decoded['data'];
  }

  Future<PilotOverview> getOverview() async {
    final data = await _call('overview') as Map<String, dynamic>;
    return PilotOverview.fromJson(data);
  }

  Future<List<ProxyNodeInfo>> listProxies() async {
    final data = await _call('list_proxies') as List<dynamic>;
    return data.map((e) => ProxyNodeInfo.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<List<LogEntry>> getLogs() async {
    final data = await _call('logs') as List<dynamic>;
    return data.map((e) => LogEntry.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<void> clearLogs() async => _call('clear_logs');
  Future<void> startEngine() async => _call('start_engine');
  Future<void> stopEngine() async => _call('stop_engine');
  Future<void> setRoutingMode(String mode) async => _call('set_routing_mode', {'mode': mode});
  Future<void> setSystemProxy(bool enabled) async => _call('set_system_proxy', {'enabled': enabled});
  Future<void> setAllowLan(bool enabled) async => _call('set_allow_lan', {'enabled': enabled});
  Future<void> setAutoStart(bool enabled) async => _call('set_auto_start', {'enabled': enabled});
  Future<void> setTun(bool enabled) async => _call('set_tun', {'enabled': enabled});
  Future<void> relaunchElevated() async => _call('relaunch_elevated');
  Future<void> setDnsCapture(bool enabled) async => _call('set_dns_capture', {'enabled': enabled});
  Future<void> updateSettings(Map<String, dynamic> settings) async =>
      _call('update_settings', {'settings': settings});

  Future<void> saveWindowBounds({
    required int width,
    required int height,
    required int x,
    required int y,
    required bool maximized,
  }) async {
    await _call('save_window_bounds', {
      'bounds': {
        'width': width,
        'height': height,
        'x': x,
        'y': y,
        'maximized': maximized,
      },
    });
  }

  Future<ExitIpInfo> refreshExitIp({String? mode}) async {
    final data = await _call('refresh_exit_ip', {'mode': mode}) as Map<String, dynamic>;
    return ExitIpInfo.fromJson(data);
  }

  Future<List<ServiceProbeResult>> refreshProbes() async {
    final data = await _call('refresh_probes') as List<dynamic>;
    return data.map((e) => ServiceProbeResult.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<ServiceProbeResult> probeSingleService(String id) async {
    final data = await _call('probe_single_service', {'id': id}) as Map<String, dynamic>;
    return ServiceProbeResult.fromJson(data);
  }

  Future<void> saveServiceProbes(List<ServiceProbeEntry> entries) async {
    await _call('save_service_probes', {
      'service_probes': entries.map((e) => e.toJson()).toList(),
    });
  }

  Future<void> resetServiceProbes() async => _call('reset_service_probes');

  Future<void> selectProxy(String group, String target) async =>
      _call('select_proxy', {'group': group, 'target': target});

  Future<int> testDelay(String proxyName) async {
    final data = await _call('test_delay', {'proxy_name': proxyName}) as Map<String, dynamic>;
    return (data['delay_ms'] ?? 0) as int;
  }

  Future<Map<String, int?>> batchTestDelays(String groupName) async {
    final data = await _call('batch_test_delays', {'group_name': groupName}) as Map<String, dynamic>;
    return data.map((k, v) => MapEntry(k, v is int ? v : null));
  }

  Future<void> closeAllConnections() async => _call('close_all_connections');
  Future<void> closeConnection(String id) async => _call('close_connection', {'id': id});

  Future<void> pairBegin(String input, {String? hubVerifyKey}) async {
    await _call('pair_begin', {
      'input': input,
      'hub_verify_key': (hubVerifyKey == null || hubVerifyKey.trim().isEmpty) ? null : hubVerifyKey.trim(),
    });
  }

  Future<void> pairFinish(String pendingId, {String? label}) async {
    await _call('pair_finish', {
      'pending_id': pendingId,
      'label': (label == null || label.trim().isEmpty) ? null : label.trim(),
    });
  }

  Future<void> pairCancel(String pendingId) async => _call('pair_cancel', {'pending_id': pendingId});

  Future<void> importYaml(String name, String yaml) async =>
      _call('import_yaml', {'name': name, 'yaml': yaml});

  Future<void> importUris(String name, String uris) async =>
      _call('import_uris', {'name': name, 'uris': uris});

  Future<void> importUrl(String name, String url) async =>
      _call('import_url', {'name': name, 'url': url});

  Future<void> activateProfile(String id) async => _call('activate_profile', {'profile_id': id});
  Future<void> syncProfile(String id) async => _call('sync_profile', {'profile_id': id});
  Future<void> deleteProfile(String id) async => _call('delete_profile', {'profile_id': id});

  Future<Map<String, dynamic>> attachMobileTunFd(int fd, int mtu) async {
    return (await _call('attach_mobile_tun_fd', {'fd': fd, 'mtu': mtu})) as Map<String, dynamic>;
  }

  Future<void> detachMobileTunFd() async => _call('detach_mobile_tun_fd');

  Future<void> setMihomoBinaryPath(String path) async =>
      _call('set_mihomo_binary_path', {'path': path});

  Future<Map<String, dynamic>> fetchFleetSnapshot({
    String? profileId,
    String window = '24h',
  }) async {
    final data = await _call('fleet_snapshot', {
      'profile_id': profileId,
      'window': window,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> fetchFleetRoutingExplain({
    String? profileId,
    required String target,
    String? policy,
  }) async {
    final data = await _call('fleet_routing_explain', {
      'profile_id': profileId,
      'target': target,
      'policy': policy,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> fleetOperatePlan({
    String? profileId,
    required String action,
    String? resourceId,
    Map<String, dynamic>? payload,
  }) async {
    final data = await _call('fleet_operate_plan', {
      'profile_id': profileId,
      'action': action,
      'resource_id': resourceId,
      'payload': payload ?? const <String, dynamic>{},
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> fleetOperateCommit({
    String? profileId,
    required String planId,
    bool confirmHighRisk = true,
    bool biometricAttested = false,
  }) async {
    final data = await _call('fleet_operate_commit', {
      'profile_id': profileId,
      'plan_id': planId,
      'confirm_high_risk': confirmHighRisk,
      'biometric_attested': biometricAttested,
    });
    return Map<String, dynamic>.from(data as Map);
  }

  Future<List<String>> addRuleOverride(String rule) async {
    final data = await _call('add_rule_override', {'rule': rule}) as List<dynamic>;
    return data.map((e) => e.toString()).toList();
  }

  Future<List<String>> removeRuleOverride(String rule) async {
    final data = await _call('remove_rule_override', {'rule': rule}) as List<dynamic>;
    return data.map((e) => e.toString()).toList();
  }

  Future<Map<String, dynamic>> explainLocalRule(String target) async {
    final data = await _call('explain_local_rule', {'target': target});
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> queryLedger(String window) async {
    final data = await _call('query_ledger', {'window': window});
    return Map<String, dynamic>.from(data as Map);
  }

  Future<void> clearLedger() async => _call('clear_ledger');

  Future<Map<String, dynamic>> runLeakCheck() async {
    final data = await _call('run_leak_check');
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> checkForUpdates() async {
    final data = await _call('check_for_updates');
    return Map<String, dynamic>.from(data as Map);
  }

  Future<Map<String, dynamic>> syncPilotPrefs(String direction, {String? profileId}) async {
    final data = await _call('sync_pilot_prefs', {
      'direction': direction,
      'profile_id': profileId,
    });
    return Map<String, dynamic>.from(data as Map);
  }
}
