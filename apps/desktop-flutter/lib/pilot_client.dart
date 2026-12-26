import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';

/// Zero-dependency loopback IPC client talking directly to the bundled windowless
/// Rust `pilot-daemon.exe` (same `ftlnav-pilot-core`, Mihomo v1.19.36, Win32 JobGuard, DPAPI).
class PilotDaemonClient {
  Process? _daemon;
  int? _port;
  final HttpClient _http = HttpClient()
    ..findProxy = ((_) => 'DIRECT')
    ..connectionTimeout = const Duration(seconds: 6)
    ..idleTimeout = const Duration(seconds: 30);

  int? get port => _port;

  static String? _locateSidecar(String name) {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidates = [
      '$exeDir${Platform.pathSeparator}sidecars${Platform.pathSeparator}$name',
      '$exeDir${Platform.pathSeparator}$name',
      '${Directory.current.path}${Platform.pathSeparator}sidecars${Platform.pathSeparator}$name',
    ];
    for (final p in candidates) {
      if (File(p).existsSync()) return p;
    }
    return null;
  }

  Future<void> start() async {
    // Allow external daemon URL override for automated testing/dev
    final externalPort = int.tryParse(Platform.environment['FTLNAV_PILOT_DAEMON_PORT'] ?? '');
    if (externalPort != null && externalPort > 0) {
      _port = externalPort;
      await _waitReady();
      return;
    }

    final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final freePort = srv.port;
    await srv.close();
    _port = freePort;

    final daemonBin = _locateSidecar('pilot-daemon.exe') ?? _locateSidecar('pilot-preview.exe');
    if (daemonBin == null) {
      throw StateError('pilot-daemon.exe not found in sidecars/ folder');
    }
    final mihomoBin = _locateSidecar('mihomo.exe');
    final env = Map<String, String>.from(Platform.environment);
    if (mihomoBin != null && (env['FTLNAV_PILOT_MIHOMO_BIN'] ?? '').isEmpty) {
      env['FTLNAV_PILOT_MIHOMO_BIN'] = mihomoBin;
    }

    final args = <String>[
      '--port',
      '$freePort',
      '--parent-pid',
      '$pid',
    ];
    final customDataDir = Platform.environment['FTLNAV_PILOT_DATA_DIR'];
    if (customDataDir != null && customDataDir.isNotEmpty) {
      args.addAll(['--data-dir', customDataDir]);
    }

    _daemon = await Process.start(
      daemonBin,
      args,
      environment: env,
      mode: ProcessStartMode.normal,
    );
    await _waitReady();
  }

  Future<void> _waitReady() async {
    for (var i = 0; i < 40; i++) {
      try {
        await getOverview();
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    }
    throw StateError('pilot-daemon did not respond on 127.0.0.1:$_port');
  }

  Future<void> shutdown() async {
    try {
      await _req('POST', '/api/engine/stop', body: const {}).timeout(const Duration(seconds: 2));
    } catch (_) {}
    _daemon?.kill();
    _daemon = null;
    _http.close(force: true);
  }

  Future<dynamic> _req(String method, String path, {Object? body}) async {
    final p = _port;
    if (p == null) throw StateError('Daemon not initialized');
    final uri = Uri.parse('http://127.0.0.1:$p$path');
    final req = await _http.openUrl(method, uri);
    req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
    if (body != null) {
      req.add(utf8.encode(jsonEncode(body)));
    }
    final resp = await req.close();
    final raw = await resp.transform(utf8.decoder).join();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    if (resp.statusCode >= 400 || decoded['ok'] != true) {
      throw Exception(decoded['error']?.toString() ?? 'HTTP ${resp.statusCode}');
    }
    return decoded['data'];
  }

  Future<PilotOverview> getOverview() async {
    final data = await _req('GET', '/api/overview') as Map<String, dynamic>;
    return PilotOverview.fromJson(data);
  }

  Future<List<ProxyNodeInfo>> listProxies() async {
    final data = await _req('GET', '/api/proxies') as List<dynamic>;
    return data.map((e) => ProxyNodeInfo.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<List<LogEntry>> getLogs() async {
    final data = await _req('GET', '/api/logs') as List<dynamic>;
    return data.map((e) => LogEntry.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<void> clearLogs() async => _req('DELETE', '/api/logs');
  Future<void> startEngine() async => _req('POST', '/api/engine/start', body: const {});
  Future<void> stopEngine() async => _req('POST', '/api/engine/stop', body: const {});
  Future<void> setRoutingMode(String mode) async => _req('PUT', '/api/mode', body: {'mode': mode});
  Future<void> setSystemProxy(bool enabled) async => _req('PUT', '/api/system-proxy', body: {'enabled': enabled});
  Future<void> setAllowLan(bool enabled) async => _req('PUT', '/api/allow-lan', body: {'enabled': enabled});
  Future<void> setAutoStart(bool enabled) async => _req('PUT', '/api/auto-start', body: {'enabled': enabled});
  Future<void> setTun(bool enabled) async => _req('PUT', '/api/tun', body: {'enabled': enabled});
  Future<void> relaunchElevated() async => _req('POST', '/api/tun/elevate', body: const {});
  Future<void> setDnsCapture(bool enabled) async => _req('PUT', '/api/dns-capture', body: {'enabled': enabled});
  Future<void> updateSettings(Map<String, dynamic> settings) async => _req('PUT', '/api/settings', body: settings);

  Future<ExitIpInfo> refreshExitIp({String? mode}) async {
    final data = await _req('POST', '/api/exit-ip/refresh', body: {'mode': mode}) as Map<String, dynamic>;
    return ExitIpInfo.fromJson(data);
  }

  Future<List<ServiceProbeResult>> refreshProbes() async {
    final data = await _req('POST', '/api/probes/refresh', body: const {}) as List<dynamic>;
    return data.map((e) => ServiceProbeResult.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<ServiceProbeResult> probeSingleService(String id) async {
    final data = await _req('POST', '/api/probes/${Uri.encodeComponent(id)}', body: const {}) as Map<String, dynamic>;
    return ServiceProbeResult.fromJson(data);
  }

  Future<void> saveServiceProbes(List<ServiceProbeEntry> entries) async {
    await _req('PUT', '/api/probes/catalog', body: {
      'service_probes': entries.map((e) => e.toJson()).toList(),
    });
  }

  Future<void> resetServiceProbes() async {
    await _req('POST', '/api/probes/reset', body: const {});
  }

  Future<void> selectProxy(String group, String target) async {
    await _req('POST', '/api/proxies/select', body: {'group': group, 'target': target});
  }

  Future<int> testDelay(String proxyName) async {
    final data = await _req('POST', '/api/proxies/delay', body: {'proxy_name': proxyName}) as Map<String, dynamic>;
    return (data['delay_ms'] ?? 0) as int;
  }

  Future<Map<String, int?>> batchTestDelays(String groupName) async {
    final data = await _req('POST', '/api/proxies/batch-delay', body: {'group_name': groupName}) as Map<String, dynamic>;
    return data.map((k, v) => MapEntry(k, v is int ? v : null));
  }

  Future<void> closeAllConnections() async => _req('DELETE', '/api/connections');
  Future<void> closeConnection(String id) async => _req('DELETE', '/api/connections/${Uri.encodeComponent(id)}');

  Future<void> pairBegin(String input, {String? hubVerifyKey}) async {
    await _req('POST', '/api/pairing/begin', body: {
      'input': input,
      'hub_verify_key': (hubVerifyKey == null || hubVerifyKey.trim().isEmpty) ? null : hubVerifyKey.trim(),
    });
  }

  Future<void> pairFinish(String pendingId, {String? label}) async {
    await _req('POST', '/api/pairing/${Uri.encodeComponent(pendingId)}/finish', body: {
      'label': (label == null || label.trim().isEmpty) ? null : label.trim(),
    });
  }

  Future<void> pairCancel(String pendingId) async {
    await _req('POST', '/api/pairing/${Uri.encodeComponent(pendingId)}/cancel', body: const {});
  }

  Future<void> importYaml(String name, String yaml) async {
    await _req('POST', '/api/profiles/import-yaml', body: {'name': name, 'yaml': yaml});
  }

  Future<void> importUris(String name, String uris) async {
    await _req('POST', '/api/profiles/import-uri', body: {'name': name, 'uris': uris});
  }

  Future<void> importUrl(String name, String url) async {
    await _req('POST', '/api/profiles/import-url', body: {'name': name, 'url': url});
  }

  Future<void> activateProfile(String id) async {
    await _req('POST', '/api/profiles/${Uri.encodeComponent(id)}/activate', body: const {});
  }

  Future<void> syncProfile(String id) async {
    await _req('POST', '/api/profiles/${Uri.encodeComponent(id)}/sync', body: const {});
  }

  Future<void> deleteProfile(String id) async {
    await _req('DELETE', '/api/profiles/${Uri.encodeComponent(id)}');
  }
}
