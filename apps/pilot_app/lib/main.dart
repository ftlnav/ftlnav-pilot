import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'pages/dashboard_page.dart';
import 'pages/fleet_commander_page.dart';
import 'pages/profiles_page.dart';
import 'pages/proxies_page.dart';
import 'pages/secondary_pages.dart';
import 'pilot_controller.dart';
import 'widgets/service_probe_drawer.dart';
import 'widgets/sparkline_card.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PilotApp());
}

class PilotApp extends StatefulWidget {
  final PilotController? controller;
  const PilotApp({super.key, this.controller});

  @override
  State<PilotApp> createState() => _PilotAppState();
}

class _PilotAppState extends State<PilotApp> with WidgetsBindingObserver {
  late final PilotController _ctrl;
  late final bool _ownsController;
  late final AppLifecycleListener _lifecycle;
  int _tabIndex = 0;
  bool _sidebarCollapsed = false;
  bool _probeDrawerOpen = false;
  bool _alwaysOnTop = false;
  bool _maximized = false;
  bool? _lastSyncedCloseToTray;
  bool? _lastSyncedDarkFrame;
  bool? _lastSyncedHotkeys;
  bool _boundsRestored = false;
  bool _startMinApplied = false;
  static const _winChannel = MethodChannel('ftlnav.pilot/window');

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _ctrl = widget.controller ?? PilotController();
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        await _ctrl.client.shutdown();
        return AppExitResponse.exit;
      },
    );
    if (Platform.isWindows) {
      _winChannel.setMethodCallHandler(_handleNativeWinCall);
    }
    _ctrl.addListener(_onCtrlUpdate);
    if (_ownsController) {
      unawaited(_ctrl.init());
    }
  }

  Future<dynamic> _handleNativeWinCall(MethodCall call) async {
    if (call.method == 'onTrayCommand') {
      final cmd = call.arguments as String? ?? '';
      switch (cmd) {
        case 'toggle_core':
          unawaited(_ctrl.runAction(() => _ctrl.isRunning ? _ctrl.client.stopEngine() : _ctrl.client.startEngine()));
          break;
        case 'mode_rule':
          unawaited(_ctrl.runAction(() => _ctrl.client.setRoutingMode('rule')));
          break;
        case 'mode_global':
          unawaited(_ctrl.runAction(() => _ctrl.client.setRoutingMode('global')));
          break;
        case 'mode_direct':
          unawaited(_ctrl.runAction(() => _ctrl.client.setRoutingMode('direct')));
          break;
        case 'prepare_shutdown':
        case 'quit':
          await _ctrl.client.shutdown();
          await _winInvoke('confirmShutdown');
          break;
      }
    } else if (call.method == 'hotkeyToggleProxy') {
      final enabled = _ctrl.overview?.systemProxy.enabledByPilot ?? false;
      unawaited(_ctrl.runAction(
        () => _ctrl.client.setSystemProxy(!enabled),
        okNote: _ctrl.isZh ? (enabled ? '全局快捷键：已关闭系统代理' : '全局快捷键：已开启系统代理') : 'Hotkey: toggled system proxy',
      ));
    } else if (call.method == 'hotkeyCycleMode') {
      final cur = _ctrl.overview?.settings.routingMode ?? 'rule';
      final next = cur == 'rule' ? 'global' : (cur == 'global' ? 'direct' : 'rule');
      unawaited(_ctrl.runAction(
        () => _ctrl.client.setRoutingMode(next),
        okNote: _ctrl.isZh ? '全局快捷键：切换至 ${next.toUpperCase()} 模式' : 'Hotkey: mode -> $next',
      ));
    } else if (call.method == 'onWindowState') {
      final map = call.arguments as Map?;
      final max = map?['maximized'] == true;
      if (mounted && _maximized != max) {
        setState(() => _maximized = max);
      }
    } else if (call.method == 'onWindowBounds') {
      final map = call.arguments as Map?;
      if (map != null && _ctrl.client.isStarted) {
        final x = (map['x'] as num?)?.toInt() ?? 80;
        final y = (map['y'] as num?)?.toInt() ?? 50;
        final w = (map['width'] as num?)?.toInt() ?? 1340;
        final h = (map['height'] as num?)?.toInt() ?? 860;
        final max = map['maximized'] == true;
        unawaited(_ctrl.client
            .saveWindowBounds(width: w, height: h, x: x, y: y, maximized: max)
            .catchError((_) {}));
      }
    }
  }

  void _onCtrlUpdate() {
    if (!mounted) return;
    if (Platform.isWindows) {
      final s = _ctrl.overview?.settings;
      if (s != null) {
        if (s.closeToTray != _lastSyncedCloseToTray) {
          _lastSyncedCloseToTray = s.closeToTray;
          unawaited(_winChannel.invokeMethod('setCloseToTray', {'enabled': s.closeToTray}).catchError((_) {}));
        }
        if (s.globalHotkeysEnabled != _lastSyncedHotkeys) {
          _lastSyncedHotkeys = s.globalHotkeysEnabled;
          unawaited(_winChannel.invokeMethod('setGlobalHotkeys', {'enabled': s.globalHotkeysEnabled}).catchError((_) {}));
        }
        if (!_startMinApplied) {
          _startMinApplied = true;
          if (s.startMinimized) {
            unawaited(_winChannel.invokeMethod('hideToTray').catchError((_) {}));
          }
        }
        if (!_boundsRestored) {
          _boundsRestored = true;
          final rawBounds = s.raw['window_bounds'];
          if (rawBounds is Map) {
            unawaited(_winChannel.invokeMethod('setWindowBounds', {
              'x': (rawBounds['x'] as num?)?.toInt() ?? 80,
              'y': (rawBounds['y'] as num?)?.toInt() ?? 50,
              'width': (rawBounds['width'] as num?)?.toInt() ?? 1340,
              'height': (rawBounds['height'] as num?)?.toInt() ?? 860,
              'maximized': rawBounds['maximized'] == true,
            }).catchError((_) {}));
          }
        }
      }
    }
    setState(() {});
  }

  @override
  void didChangePlatformBrightness() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _ctrl.removeListener(_onCtrlUpdate);
    if (_ownsController) {
      _ctrl.dispose();
    }
    super.dispose();
  }

  Future<void> _winInvoke(String method, [Map<String, dynamic>? args]) async {
    if (!Platform.isWindows) return;
    try {
      await _winChannel.invokeMethod(method, args);
    } catch (_) {}
  }

  Future<void> _togglePin() async {
    final next = !_alwaysOnTop;
    setState(() => _alwaysOnTop = next);
    await _winInvoke('setAlwaysOnTop', {'enabled': next});
  }

  void _showAboutDialog(BuildContext context, PilotPalette p) {
    final ov = _ctrl.overview;
    final isZh = _ctrl.isZh;
    final platformTag = Platform.isAndroid ? 'Android Flutter + Rust FFI (.so)' : 'Windows Flutter + Rust FFI (.dll)';
    final facts = [
      ('Edition', platformTag),
      ('Version', 'v${ov?.version ?? '0.2.0-alpha.1'} (${ov?.license ?? 'GPL-3.0-only'})'),
      ('FFI Runtime', 'In-Process Single-Process (${_ctrl.client.ffiVersion ?? '0.2.0-alpha.1'})'),
      ('Proxy Core', '${ov?.engine.version ?? 'mihomo'} (PID ${ov?.engine.pid ?? '—'})'),
      ('Process Guard', (ov?.engine.jobObjectActive ?? false) ? 'Win32 JobObject (KILL_ON_JOB_CLOSE)' : (Platform.isAndroid ? 'Android PilotVpnService' : 'Standby')),
      ('Storage', '${ov?.storageBackend ?? 'OS Protected'} · ${ov?.dataDir ?? ''}'),
      ('LAN / Mixed Port', '${ov?.lanIp ?? '127.0.0.1'}:${ov?.settings.mixedPort ?? 17890}'),
      ('Service Probes', '${ov?.serviceProbesCatalog.length ?? 13} targets · rev #${ov?.serviceProbesRevision ?? 0}'),
    ];
    final copyText = facts.map((f) => '${f.$1}: ${f.$2}').join('\n');
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
        title: Text(
          'FTL Nav Pilot · v${ov?.version ?? '0.2.0-alpha.1'}',
          style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final f in facts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 118, child: Text(f.$1, style: TextStyle(fontSize: 12, color: p.muted))),
                      Expanded(child: Text(f.$2, style: TextStyle(fontSize: 12, color: p.text, fontWeight: FontWeight.w600))),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          OutlinedButton.icon(
            onPressed: () => Clipboard.setData(ClipboardData(text: copyText)),
            icon: const Icon(Icons.copy_rounded, size: 14),
            label: Text(isZh ? '复制诊断' : 'Copy'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: p.accent),
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(isZh ? '关闭' : 'Close'),
          ),
        ],
      ),
    );
  }

  Widget _buildActivePage(PilotPalette p) {
    switch (_tabIndex) {
      case 0:
        return DashboardPage(
          palette: p,
          ctrl: _ctrl,
          onOpenProbeDrawer: () => setState(() => _probeDrawerOpen = true),
          onNavigateTab: (i) => setState(() => _tabIndex = i),
        );
      case 1:
        return ProxiesPage(palette: p, ctrl: _ctrl);
      case 2:
        return ProfilesPage(palette: p, ctrl: _ctrl);
      case 3:
        return RequestsPage(palette: p, ctrl: _ctrl);
      case 4:
        return ToolsPage(palette: p, ctrl: _ctrl);
      case 5:
        return FleetCommanderPage(palette: p, ctrl: _ctrl);
      default:
        return SettingsPage(palette: p, ctrl: _ctrl);
    }
  }

  @override
  Widget build(BuildContext context) {
    final platformBrightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final p = PilotPalette.resolve(_ctrl.skin, _ctrl.themeMode, platformBrightness);
    if (Platform.isWindows && _lastSyncedDarkFrame != !p.isLight) {
      _lastSyncedDarkFrame = !p.isLight;
      unawaited(_winInvoke('setDarkFrame', {'dark': !p.isLight}));
    }
    final isZh = _ctrl.isZh;
    final ov = _ctrl.overview;
    final activeProf = ov?.activeProfile;
    final tel = ov?.telemetry;
    final up = splitRate(tel?.uploadBps ?? 0);
    final down = splitRate(tel?.downloadBps ?? 0);
    final skin = _ctrl.skin;

    final navItems = [
      (Icons.dashboard_rounded, isZh ? '仪表盘' : 'Dashboard'),
      (Icons.public_rounded, isZh ? '代理' : 'Proxies'),
      (Icons.description_rounded, isZh ? '配置' : 'Profiles'),
      (Icons.history_rounded, isZh ? '请求' : 'Requests'),
      (Icons.build_rounded, isZh ? '工具' : 'Tools'),
      (Icons.radar_rounded, isZh ? '舰队' : 'Fleet'),
      (Icons.settings_rounded, isZh ? '设置' : 'Settings'),
    ];

    return MaterialApp(
      title: 'FTL Nav Pilot',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: p.isLight ? Brightness.light : Brightness.dark,
        scaffoldBackgroundColor: p.canvas,
        colorScheme: ColorScheme.fromSeed(
          seedColor: p.accent,
          brightness: p.isLight ? Brightness.light : Brightness.dark,
        ),
        fontFamily: Platform.isWindows ? 'Microsoft YaHei UI' : null,
        useMaterial3: true,
      ),
      home: LayoutBuilder(
        builder: (ctx, constraints) {
          final isCompactMobile = Platform.isAndroid || constraints.maxWidth < 760;

          if (isCompactMobile) {
            return _buildMobileShell(ctx, p, isZh, navItems, activeProf);
          }
          return _buildDesktopShell(ctx, p, isZh, skin, navItems, activeProf, up, down);
        },
      ),
    );
  }

  Widget _buildMobileShell(
    BuildContext ctx,
    PilotPalette p,
    bool isZh,
    List<(IconData, String)> navItems,
    dynamic activeProf,
  ) {
    // 5 crisp mobile bottom destinations: Dashboard(0), Proxies(1), Profiles(2), Fleet(5), Settings(6)
    const mobileTabMap = [0, 1, 2, 5, 6];
    final mobileNavIdx = mobileTabMap.indexOf(_tabIndex).clamp(0, mobileTabMap.length - 1);
    return Scaffold(
      backgroundColor: p.canvas,
      appBar: AppBar(
        backgroundColor: p.surface,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 12,
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: Image.asset('assets/app_icon.png', width: 20, height: 20, errorBuilder: (_, __, ___) => Icon(Icons.explore_rounded, size: 20, color: p.accent)),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'FTL Nav Pilot',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.text),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: (_ctrl.isRunning || _ctrl.androidVpnActive ? p.good : p.muted).withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                (_ctrl.isRunning || _ctrl.androidVpnActive) ? (isZh ? '在线' : 'ON') : (isZh ? '待机' : 'IDLE'),
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: (_ctrl.isRunning || _ctrl.androidVpnActive) ? p.good : p.muted,
                ),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.history_rounded, size: 20, color: _tabIndex == 3 ? p.accent : p.muted),
            tooltip: isZh ? '请求与日志' : 'Requests',
            onPressed: () => setState(() => _tabIndex = 3),
          ),
          IconButton(
            icon: Icon(Icons.monitor_heart_outlined, size: 20, color: p.accent),
            tooltip: isZh ? '服务状态' : 'Service Health',
            onPressed: () => setState(() => _probeDrawerOpen = true),
          ),
          IconButton(
            icon: Icon(Icons.info_outline_rounded, size: 20, color: p.muted),
            onPressed: () => _showAboutDialog(ctx, p),
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              _buildNoticeBanner(p),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: _buildActivePage(p),
                ),
              ),
            ],
          ),
          if (_probeDrawerOpen)
            Positioned.fill(
              child: Container(
                color: Colors.black54,
                alignment: Alignment.centerRight,
                child: SizedBox(
                  width: MediaQuery.of(ctx).size.width * 0.92,
                  child: ServiceProbeDrawer(
                    palette: p,
                    ctrl: _ctrl,
                    onClose: () => setState(() => _probeDrawerOpen = false),
                  ),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: p.surface,
        indicatorColor: p.accentSoft,
        selectedIndex: mobileNavIdx,
        height: 62,
        onDestinationSelected: (i) => setState(() => _tabIndex = mobileTabMap[i]),
        destinations: [
          for (final realIdx in mobileTabMap)
            NavigationDestination(
              icon: Icon(navItems[realIdx].$1, size: 20, color: p.muted),
              selectedIcon: Icon(navItems[realIdx].$1, size: 20, color: p.accent),
              label: navItems[realIdx].$2,
            ),
        ],
      ),
    );
  }

  Widget _buildDesktopShell(
    BuildContext ctx,
    PilotPalette p,
    bool isZh,
    String skin,
    List<(IconData, String)> navItems,
    dynamic activeProf,
    ({String num, String unit}) up,
    ({String num, String unit}) down,
  ) {
    final isClassicTopbar = skin == 'classic';
    final isMinimal = skin == 'minimal';

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () => setState(() => _tabIndex = 0),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () => setState(() => _tabIndex = 1),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () => setState(() => _tabIndex = 2),
        const SingleActivator(LogicalKeyboardKey.digit4, control: true): () => setState(() => _tabIndex = 3),
        const SingleActivator(LogicalKeyboardKey.digit5, control: true): () => setState(() => _tabIndex = 4),
        const SingleActivator(LogicalKeyboardKey.digit6, control: true): () => setState(() => _tabIndex = 5),
        const SingleActivator(LogicalKeyboardKey.digit7, control: true): () => setState(() => _tabIndex = 6),
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): () => _ctrl.refreshAll(),
        const SingleActivator(LogicalKeyboardKey.keyH, control: true, shift: true): () => _ctrl.togglePrivacyMask(),
        const SingleActivator(LogicalKeyboardKey.comma, control: true): () => setState(() => _tabIndex = 6),
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_probeDrawerOpen) setState(() => _probeDrawerOpen = false);
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: p.canvas,
          body: Column(
            children: [
              // Native 38px Frameless Titlebar (drag region + double-click maximize + native Win32 caption buttons)
              Container(
                height: 38,
                padding: const EdgeInsets.only(left: 8, right: 4),
                decoration: BoxDecoration(
                  color: p.surface,
                  border: Border(bottom: BorderSide(color: p.border)),
                ),
                child: Row(
                  children: [
                    if (!isClassicTopbar)
                      IconButton(
                        icon: Icon(Icons.view_sidebar_outlined, size: 16, color: p.muted),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                        tooltip: _sidebarCollapsed ? (isZh ? '展开侧栏' : 'Expand') : (isZh ? '收起侧栏' : 'Collapse'),
                        onPressed: () => setState(() => _sidebarCollapsed = !_sidebarCollapsed),
                      ),
                    const SizedBox(width: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Image.asset('assets/app_icon.png', width: 18, height: 18, errorBuilder: (_, __, ___) => Icon(Icons.explore_rounded, size: 17, color: p.accent)),
                    ),
                    const SizedBox(width: 7),
                    Text('FTL Nav Pilot', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: p.text)),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: p.accentSoft,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: p.accent.withValues(alpha: 0.45)),
                      ),
                      child: Text(
                        p.isHud ? 'FLIGHT HUD' : 'FFI · 1-PROC',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: p.accent),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Tooltip(
                      message: isZh ? '隐私打码演示模式 (Ctrl+Shift+H)' : 'Privacy Mask Mode (Ctrl+Shift+H)',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: _ctrl.togglePrivacyMask,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                          decoration: BoxDecoration(
                            color: _ctrl.privacyMask ? p.warn.withValues(alpha: 0.2) : Colors.transparent,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Icon(
                            _ctrl.privacyMask ? Icons.visibility_off_rounded : Icons.visibility_outlined,
                            size: 15,
                            color: _ctrl.privacyMask ? p.warn : p.muted,
                          ),
                        ),
                      ),
                    ),
                    // Draggable titlebar spacer
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onPanStart: (_) => _winInvoke('startDrag'),
                        onDoubleTap: () => _winInvoke('toggleMaximize'),
                        child: isClassicTopbar
                            ? SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                padding: const EdgeInsets.symmetric(horizontal: 14),
                                child: Row(
                                  children: [
                                    for (var i = 0; i < navItems.length; i++)
                                      Padding(
                                        padding: const EdgeInsets.only(right: 4),
                                        child: InkWell(
                                          borderRadius: BorderRadius.circular(7),
                                          onTap: () => setState(() => _tabIndex = i),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                            decoration: BoxDecoration(
                                              color: _tabIndex == i ? p.accentSoft : Colors.transparent,
                                              borderRadius: BorderRadius.circular(7),
                                              border: Border.all(
                                                color: _tabIndex == i ? p.accent.withValues(alpha: 0.45) : Colors.transparent,
                                              ),
                                            ),
                                            child: Text(
                                              navItems[i].$2,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: _tabIndex == i ? FontWeight.w700 : FontWeight.w500,
                                                color: _tabIndex == i ? p.text : p.muted,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              )
                            : const SizedBox.expand(),
                      ),
                    ),
                    if (activeProf != null && !isMinimal)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          color: p.surfaceAlt,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: p.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.verified_user_rounded, size: 12, color: p.good),
                            const SizedBox(width: 5),
                            Text(
                              '${activeProf.name} · rev #${activeProf.revision}',
                              style: TextStyle(fontSize: 11, color: p.text, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    _captionBtn(
                      p,
                      _alwaysOnTop ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                      isZh ? '置顶' : 'Pin',
                      _togglePin,
                      color: _alwaysOnTop ? p.accent : p.muted,
                    ),
                    _captionBtn(p, Icons.refresh_rounded, isZh ? '刷新' : 'Refresh', () => _ctrl.refreshAll()),
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        minimumSize: const Size(28, 26),
                      ),
                      onPressed: () {
                        final s = _ctrl.overview?.settings;
                        if (s == null) return;
                        _ctrl.runAction(() => _ctrl.client.updateSettings(s.toJsonWith(language: isZh ? 'en' : 'zh-CN')));
                      },
                      child: Text(isZh ? 'EN' : '中文', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.text)),
                    ),
                    Container(width: 1, height: 16, margin: const EdgeInsets.symmetric(horizontal: 4), color: p.border),
                    _captionBtn(p, Icons.remove_rounded, isZh ? '最小化' : 'Minimize', () => _winInvoke('minimize')),
                    _captionBtn(
                      p,
                      _maximized ? Icons.filter_none_rounded : Icons.crop_square_rounded,
                      _maximized ? (isZh ? '还原' : 'Restore') : (isZh ? '最大化' : 'Maximize'),
                      () => _winInvoke('toggleMaximize'),
                    ),
                    _captionBtn(
                      p,
                      Icons.close_rounded,
                      isZh ? '关闭' : 'Close',
                      () => _winInvoke('closeWindow'),
                      isClose: true,
                    ),
                  ],
                ),
              ),

              // Main Content Area
              Expanded(
                child: Stack(
                  children: [
                    Row(
                      children: [
                        if (!isClassicTopbar)
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 190),
                            curve: Curves.easeOutCubic,
                            width: (_sidebarCollapsed || isMinimal) ? 58 : 172,
                            decoration: BoxDecoration(
                              color: p.surface,
                              border: Border(right: BorderSide(color: p.border)),
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 10),
                            child: Column(
                              children: [
                                for (var i = 0; i < navItems.length; i++)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(10),
                                      onTap: () => setState(() => _tabIndex = i),
                                      child: AnimatedContainer(
                                        duration: const Duration(milliseconds: 150),
                                        height: 38,
                                        padding: EdgeInsets.symmetric(horizontal: (_sidebarCollapsed || isMinimal) ? 0 : 12),
                                        decoration: BoxDecoration(
                                          color: _tabIndex == i ? p.accentSoft : Colors.transparent,
                                          borderRadius: BorderRadius.circular(10),
                                          border: Border.all(
                                            color: _tabIndex == i ? p.accent.withValues(alpha: 0.45) : Colors.transparent,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisAlignment: (_sidebarCollapsed || isMinimal)
                                              ? MainAxisAlignment.center
                                              : MainAxisAlignment.start,
                                          children: [
                                            Icon(navItems[i].$1, size: 18, color: _tabIndex == i ? p.accent : p.muted),
                                            if (!(_sidebarCollapsed || isMinimal)) ...[
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: Text(
                                                  navItems[i].$2,
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    fontWeight: _tabIndex == i ? FontWeight.w700 : FontWeight.w500,
                                                    color: _tabIndex == i ? p.text : p.muted,
                                                  ),
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        Expanded(
                          child: Column(
                            children: [
                              _buildNoticeBanner(p),
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: _buildActivePage(p),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    // Slide-Over Service Health Drawer (13+ Synced Services)
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      top: 0,
                      bottom: 0,
                      right: _probeDrawerOpen ? 0 : -430,
                      width: 410,
                      child: ServiceProbeDrawer(
                        palette: p,
                        ctrl: _ctrl,
                        onClose: () => setState(() => _probeDrawerOpen = false),
                      ),
                    ),
                  ],
                ),
              ),

              // 30px Native Status Bar (extra bottom breathing room for DWM frame)
              Container(
                height: 30,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 2),
                decoration: BoxDecoration(
                  color: p.surface,
                  border: Border(top: BorderSide(color: p.border)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: _ctrl.isRunning ? p.good : p.muted,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _ctrl.isRunning
                          ? (isZh ? '引擎运行中 · ${_ctrl.overview?.engine.version ?? 'mihomo'}' : 'Engine Active · ${_ctrl.overview?.engine.version ?? 'mihomo'}')
                          : (isZh ? '核心待机 · 进程内 FFI 单进程' : 'Core Standby · In-Process FFI'),
                      style: TextStyle(fontSize: 11, color: p.muted),
                    ),
                    const SizedBox(width: 14),
                    Text(
                      '↑ ${up.num} ${up.unit}   ↓ ${down.num} ${down.unit}',
                      style: TextStyle(
                        fontSize: 11,
                        color: p.text,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const Spacer(),
                    InkWell(
                      onTap: () => _showAboutDialog(ctx, p),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        child: Text(
                          'v${_ctrl.overview?.version ?? '0.2.0-alpha.1'} · ${isZh ? '关于与诊断' : 'About'}',
                          style: TextStyle(fontSize: 11, color: p.muted),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNoticeBanner(PilotPalette p) {
    final err = _ctrl.errorMessage;
    final info = _ctrl.infoMessage;
    if (err == null && info == null) return const SizedBox.shrink();
    final isErr = err != null;
    final c = isErr ? p.danger : p.good;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      color: c.withValues(alpha: 0.14),
      child: Row(
        children: [
          Icon(isErr ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded, size: 15, color: c),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              err ?? info ?? '',
              style: TextStyle(fontSize: 12, color: p.text, fontWeight: FontWeight.w500),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            icon: Icon(Icons.close_rounded, size: 14, color: p.muted),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
            onPressed: _ctrl.clearBanner,
          ),
        ],
      ),
    );
  }

  Widget _captionBtn(
    PilotPalette p,
    IconData icon,
    String tooltip,
    VoidCallback onTap, {
    Color? color,
    bool isClose = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        hoverColor: isClose ? p.danger.withValues(alpha: 0.22) : p.surfaceAlt,
        onTap: onTap,
        child: SizedBox(
          width: 30,
          height: 28,
          child: Icon(icon, size: 15, color: color ?? (isClose ? p.muted : p.muted)),
        ),
      ),
    );
  }
}
