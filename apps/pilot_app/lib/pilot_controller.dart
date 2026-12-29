import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';

import 'android_vpn_bridge.dart';
import 'models.dart';
import 'pilot_client.dart';

class PilotController extends ChangeNotifier {
  final PilotFfiClient client;
  Timer? _pollTimer;
  bool _polling = false;
  bool _prevRunning = false;

  PilotOverview? overview;
  List<ProxyNodeInfo> proxies = const [];
  List<LogEntry> logs = const [];
  Map<String, int?> delayMap = {};
  Set<String> testingNodes = {};

  bool initializing = true;
  bool busy = false;
  bool probingExit = false;
  bool probingServices = false;
  bool batchTesting = false;
  bool androidVpnActive = false;
  String? errorMessage;
  String? infoMessage;

  // 010-CMD Fleet Commander Level 1 & Level 2 state
  Map<String, dynamic>? fleetSnapshot;
  Map<String, dynamic>? fleetExplainResult;
  bool fleetLoading = false;
  bool fleetExplaining = false;
  String? fleetError;
  String? selectedFleetProfileId;

  // 009-I Daily-Driver & 009-PKG Updater state
  bool privacyMask = false;
  Map<String, dynamic>? ledgerSummary;
  String ledgerWindow = 'today';
  Map<String, dynamic>? leakReport;
  bool leakChecking = false;
  Map<String, dynamic>? updateCheck;
  bool checkingUpdate = false;
  Map<String, dynamic>? localRuleExplain;

  String maskText(String value, {String kind = 'ip'}) {
    if (!privacyMask) return value;
    if (value.isEmpty || value == '—') return value;
    if (kind == 'ip') return '•••.•••.•••.•••';
    if (kind == 'host') {
      final dot = value.lastIndexOf('.');
      return dot > 0 ? '••••••${value.substring(dot)}' : '••••••••';
    }
    return '••••••••';
  }

  void togglePrivacyMask() {
    privacyMask = !privacyMask;
    notifyListeners();
  }

  PilotController({PilotFfiClient? client}) : client = client ?? PilotFfiClient();

  bool get isZh => (overview?.settings.language ?? 'zh-CN') != 'en';
  String get skin => overview?.settings.skin ?? 'command-deck';
  String get themeMode => overview?.settings.themeMode ?? 'dark';
  bool get isRunning => overview?.engine.isRunning ?? false;

  Future<void> init({String? dataDirOverride}) async {
    try {
      await client.start(dataDirOverride: dataDirOverride);
      await refreshAll();
      if (Platform.isAndroid) {
        androidVpnActive = await AndroidVpnBridge.isVpnActive();
      }
      initializing = false;
      notifyListeners();
      _pollTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        unawaited(refreshAll());
      });
    } catch (e) {
      initializing = false;
      errorMessage = e.toString();
      notifyListeners();
    }
  }

  Future<void> refreshAll() async {
    if (_polling || !client.isStarted) return;
    _polling = true;
    try {
      final ov = await client.getOverview();
      final px = await client.listProxies().catchError((_) => <ProxyNodeInfo>[]);
      final lg = await client.getLogs().catchError((_) => <LogEntry>[]);
      overview = ov;
      proxies = px;
      logs = lg;
      for (final p in px) {
        if (p.delayMs != null && !testingNodes.contains(p.name)) {
          delayMap[p.name] = p.delayMs;
        }
      }
      final runningNow = ov.engine.isRunning;
      if (runningNow && !_prevRunning) {
        _prevRunning = true;
        unawaited(refreshExitIp());
        unawaited(refreshProbes());
      } else if (!runningNow) {
        _prevRunning = false;
      }
      notifyListeners();
    } catch (e) {
      errorMessage = e.toString();
      notifyListeners();
    } finally {
      _polling = false;
    }
  }

  void clearBanner() {
    errorMessage = null;
    infoMessage = null;
    notifyListeners();
  }

  Future<void> runAction(Future<void> Function() fn, {String? okNote}) async {
    busy = true;
    errorMessage = null;
    infoMessage = null;
    notifyListeners();
    try {
      await fn();
      if (okNote != null) infoMessage = okNote;
      await refreshAll();
    } catch (e) {
      errorMessage = e.toString().replaceFirst('Exception: ', '');
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> toggleAndroidVpn(bool enable) async {
    await runAction(() async {
      if (enable) {
        // Fail closed before establishing Android TUN so device IPv4 is never blackholed without a profile.
        if ((overview?.profiles.isEmpty ?? true)) {
          throw Exception(isZh
              ? '请先配对 FTL Hub 或导入订阅配置，再开启 Android VPN 隧道'
              : 'Pair with a Hub or import a profile before enabling Android VPN');
        }
        final s = overview?.settings;
        final port = s?.mixedPort ?? 17890;
        final res = await AndroidVpnBridge.startVpn(
          mixedPort: port,
          mtu: 1500,
          perAppMode: s?.androidPerAppMode ?? 'all',
          selectedPackages: s?.androidPerAppPackages ?? const [],
          ipv6Enabled: s?.androidIpv6Enabled ?? false,
        );
        if (!res.started || res.tunFd < 0) {
          throw Exception(res.error ?? 'Android VpnService consent denied or failed');
        }
        try {
          await client.attachMobileTunFd(res.tunFd, res.mtu);
          await client.startEngine();
          androidVpnActive = true;
        } catch (e) {
          // Strict rollback: never leave VpnService active if Mihomo failed to start on the TUN fd.
          await client.detachMobileTunFd().catchError((_) {});
          await AndroidVpnBridge.stopVpn().catchError((_) => false);
          androidVpnActive = false;
          rethrow;
        }
      } else {
        // Ordered teardown: stop Mihomo first, detach fd, then close VpnService ParcelFileDescriptor.
        await client.stopEngine().catchError((_) {});
        await client.detachMobileTunFd().catchError((_) {});
        await AndroidVpnBridge.stopVpn();
        androidVpnActive = false;
      }
    });
  }

  Future<void> refreshExitIp({String? mode}) async {
    probingExit = true;
    notifyListeners();
    try {
      await client.refreshExitIp(mode: mode);
      await refreshAll();
    } catch (e) {
      errorMessage = e.toString().replaceFirst('Exception: ', '');
    } finally {
      probingExit = false;
      notifyListeners();
    }
  }

  Future<void> refreshProbes() async {
    probingServices = true;
    notifyListeners();
    try {
      await client.refreshProbes();
      await refreshAll();
    } catch (e) {
      errorMessage = e.toString().replaceFirst('Exception: ', '');
    } finally {
      probingServices = false;
      notifyListeners();
    }
  }

  Future<void> probeOne(String id) async {
    try {
      await client.probeSingleService(id);
      await refreshAll();
    } catch (e) {
      errorMessage = e.toString().replaceFirst('Exception: ', '');
      notifyListeners();
    }
  }

  Future<void> testNodeDelay(String proxyName) async {
    testingNodes.add(proxyName);
    notifyListeners();
    try {
      final ms = await client.testDelay(proxyName);
      delayMap[proxyName] = ms;
    } catch (_) {
      delayMap[proxyName] = -1;
    } finally {
      testingNodes.remove(proxyName);
      notifyListeners();
    }
  }

  Future<void> batchTestGroup(String groupName) async {
    batchTesting = true;
    notifyListeners();
    try {
      final res = await client.batchTestDelays(groupName);
      res.forEach((k, v) {
        delayMap[k] = v ?? -1;
      });
    } catch (e) {
      errorMessage = e.toString().replaceFirst('Exception: ', '');
    } finally {
      batchTesting = false;
      notifyListeners();
    }
  }

  Future<void> refreshFleetSnapshot({String? profileId, String window = '24h'}) async {
    if (!client.isStarted) return;
    final pid = profileId ?? selectedFleetProfileId;
    selectedFleetProfileId = pid;
    fleetLoading = true;
    fleetError = null;
    notifyListeners();
    try {
      fleetSnapshot = await client.fetchFleetSnapshot(profileId: pid, window: window);
      await refreshAll();
    } catch (e) {
      fleetError = e.toString().replaceFirst('Exception: ', '');
    } finally {
      fleetLoading = false;
      notifyListeners();
    }
  }

  Future<void> runFleetExplain(String target, {String? profileId, String? policy}) async {
    if (!client.isStarted || target.trim().isEmpty) return;
    fleetExplaining = true;
    fleetError = null;
    notifyListeners();
    try {
      fleetExplainResult = await client.fetchFleetRoutingExplain(
        profileId: profileId ?? selectedFleetProfileId,
        target: target.trim(),
        policy: policy,
      );
    } catch (e) {
      fleetError = e.toString().replaceFirst('Exception: ', '');
    } finally {
      fleetExplaining = false;
      notifyListeners();
    }
  }

  Future<void> refreshLedger({String? window}) async {
    if (!client.isStarted) return;
    if (window != null) ledgerWindow = window;
    try {
      ledgerSummary = await client.queryLedger(ledgerWindow);
      notifyListeners();
    } catch (_) {}
  }

  Future<void> runLeakSelfCheck() async {
    if (!client.isStarted) return;
    leakChecking = true;
    notifyListeners();
    try {
      leakReport = await client.runLeakCheck();
    } catch (e) {
      errorMessage = e.toString().replaceFirst('Exception: ', '');
    } finally {
      leakChecking = false;
      notifyListeners();
    }
  }

  Future<void> runUpdateCheck() async {
    if (!client.isStarted) return;
    checkingUpdate = true;
    notifyListeners();
    try {
      updateCheck = await client.checkForUpdates();
    } catch (e) {
      errorMessage = e.toString().replaceFirst('Exception: ', '');
    } finally {
      checkingUpdate = false;
      notifyListeners();
    }
  }

  Future<void> explainLocalTarget(String target) async {
    if (!client.isStarted || target.trim().isEmpty) return;
    try {
      localRuleExplain = await client.explainLocalRule(target.trim());
      notifyListeners();
    } catch (e) {
      errorMessage = e.toString().replaceFirst('Exception: ', '');
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    unawaited(client.shutdown());
    super.dispose();
  }
}

String formatRate(double bps) {
  if (bps < 1024) return '${bps.round()} B/s';
  if (bps < 1024 * 1024) return '${(bps / 1024).toStringAsFixed(bps < 10240 ? 1 : 0)} KB/s';
  if (bps < 1024 * 1024 * 1024) return '${(bps / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  return '${(bps / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB/s';
}

({String num, String unit}) splitRate(double bps) {
  if (bps < 1024) return (num: '${bps.round()}', unit: 'B/s');
  if (bps < 1024 * 1024) {
    return (num: (bps / 1024).toStringAsFixed(bps < 10240 ? 1 : 0), unit: 'KB/s');
  }
  if (bps < 1024 * 1024 * 1024) {
    return (num: (bps / (1024 * 1024)).toStringAsFixed(1), unit: 'MB/s');
  }
  return (num: (bps / (1024 * 1024 * 1024)).toStringAsFixed(2), unit: 'GB/s');
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

String formatMb(int bytes) {
  final mb = bytes / (1024 * 1024);
  return '${mb >= 100 ? mb.toStringAsFixed(0) : mb.toStringAsFixed(1)} MB';
}

String formatUptime(int secs) {
  final h = secs ~/ 3600;
  final m = (secs % 3600) ~/ 60;
  final s = secs % 60;
  return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

String formatAge(int ts, bool isZh) {
  if (ts <= 0) return '—';
  final diff = (DateTime.now().millisecondsSinceEpoch ~/ 1000) - ts;
  if (diff < 60) return isZh ? '刚刚更新' : 'Just now';
  if (diff < 3600) return isZh ? '更新于 ${diff ~/ 60} 分钟前' : '${diff ~/ 60}m ago';
  return isZh ? '更新于 ${diff ~/ 3600} 小时前' : '${diff ~/ 3600}h ago';
}
