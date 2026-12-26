import 'dart:async';
import 'package:flutter/foundation.dart';

import 'models.dart';
import 'pilot_client.dart';

class PilotController extends ChangeNotifier {
  final PilotDaemonClient client = PilotDaemonClient();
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
  String? errorMessage;
  String? infoMessage;

  bool get isZh => (overview?.settings.language ?? 'zh-CN') != 'en';
  String get skin => overview?.settings.skin ?? 'command-deck';
  String get themeMode => overview?.settings.themeMode ?? 'dark';
  bool get isRunning => overview?.engine.isRunning ?? false;

  Future<void> init() async {
    try {
      await client.start();
      await refreshAll();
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
    if (_polling) return;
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
