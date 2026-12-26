import 'dart:ui' show AppExitResponse;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'pages/dashboard_page.dart';
import 'pages/profiles_page.dart';
import 'pages/proxies_page.dart';
import 'pages/secondary_pages.dart';
import 'pilot_controller.dart';
import 'widgets/service_probe_drawer.dart';
import 'widgets/sparkline_card.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PilotFlutterApp());
}

class PilotFlutterApp extends StatefulWidget {
  const PilotFlutterApp({super.key});

  @override
  State<PilotFlutterApp> createState() => _PilotFlutterAppState();
}

class _PilotFlutterAppState extends State<PilotFlutterApp> with WidgetsBindingObserver {
  final PilotController _ctrl = PilotController();
  late final AppLifecycleListener _lifecycle;
  int _tabIndex = 0;
  bool _sidebarCollapsed = false;
  bool _probeDrawerOpen = false;
  bool _alwaysOnTop = false;
  static const _winChannel = MethodChannel('ftlnav.pilot/window');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        await _ctrl.client.shutdown();
        return AppExitResponse.exit;
      },
    );
    _ctrl.addListener(_onCtrlUpdate);
    _ctrl.init();
  }

  void _onCtrlUpdate() {
    if (mounted) setState(() {});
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
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _togglePin() async {
    final next = !_alwaysOnTop;
    setState(() => _alwaysOnTop = next);
    try {
      await _winChannel.invokeMethod('setAlwaysOnTop', {'enabled': next});
    } catch (_) {}
  }

  void _showAboutDialog(BuildContext context, PilotPalette p) {
    final ov = _ctrl.overview;
    final isZh = _ctrl.isZh;
    final facts = [
      ('UI Edition', 'Flutter Windows Desktop (Pure GPU 120Hz Prototype)'),
      ('Core Version', 'v${ov?.version ?? '0.1.0-alpha.4'} (${ov?.license ?? 'GPL-3.0-only'})'),
      ('Proxy Core', '${ov?.engine.version ?? 'mihomo'} (PID ${ov?.engine.pid ?? '—'})'),
      ('Win32 JobGuard', (ov?.engine.jobObjectActive ?? false) ? 'Active (KILL_ON_JOB_CLOSE)' : 'Standby'),
      ('Storage Backend', '${ov?.storageBackend ?? 'Windows DPAPI'} · ${ov?.dataDir ?? ''}'),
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
          'FTL Nav Pilot · Flutter Desktop',
          style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final f in facts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 130, child: Text(f.$1, style: TextStyle(fontSize: 12, color: p.muted))),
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

  @override
  Widget build(BuildContext context) {
    final platformBrightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final p = PilotPalette.resolve(_ctrl.skin, _ctrl.themeMode, platformBrightness);
    final isZh = _ctrl.isZh;
    final ov = _ctrl.overview;
    final activeProf = ov?.activeProfile;
    final tel = ov?.telemetry;
    final up = splitRate(tel?.uploadBps ?? 0);
    final down = splitRate(tel?.downloadBps ?? 0);

    final navItems = [
      (Icons.dashboard_rounded, isZh ? '仪表盘' : 'Dashboard'),
      (Icons.public_rounded, isZh ? '代理' : 'Proxies'),
      (Icons.description_rounded, isZh ? '配置' : 'Profiles'),
      (Icons.history_rounded, isZh ? '请求' : 'Requests'),
      (Icons.build_rounded, isZh ? '工具' : 'Tools'),
      (Icons.settings_rounded, isZh ? '设置' : 'Settings'),
    ];

    return MaterialApp(
      title: 'FTL Nav Pilot (Flutter)',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: p.isLight ? Brightness.light : Brightness.dark,
        scaffoldBackgroundColor: p.canvas,
        colorScheme: ColorScheme.fromSeed(
          seedColor: p.accent,
          brightness: p.isLight ? Brightness.light : Brightness.dark,
        ),
        fontFamily: 'Microsoft YaHei UI',
        useMaterial3: true,
      ),
      home: Builder(
        builder: (ctx) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.digit1, control: true): () => setState(() => _tabIndex = 0),
            const SingleActivator(LogicalKeyboardKey.digit2, control: true): () => setState(() => _tabIndex = 1),
            const SingleActivator(LogicalKeyboardKey.digit3, control: true): () => setState(() => _tabIndex = 2),
            const SingleActivator(LogicalKeyboardKey.digit4, control: true): () => setState(() => _tabIndex = 3),
            const SingleActivator(LogicalKeyboardKey.digit5, control: true): () => setState(() => _tabIndex = 4),
            const SingleActivator(LogicalKeyboardKey.digit6, control: true): () => setState(() => _tabIndex = 5),
            const SingleActivator(LogicalKeyboardKey.comma, control: true): () => setState(() => _tabIndex = 5),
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
                  // Top integrated command strip (40px)
                  Container(
                    height: 40,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: p.surface,
                      border: Border(bottom: BorderSide(color: p.border)),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          icon: Icon(Icons.view_sidebar_outlined, size: 17, color: p.muted),
                          tooltip: _sidebarCollapsed ? (isZh ? '展开侧栏' : 'Expand') : (isZh ? '收起侧栏' : 'Collapse'),
                          onPressed: () => setState(() => _sidebarCollapsed = !_sidebarCollapsed),
                        ),
                        Icon(Icons.explore_rounded, size: 17, color: p.accent),
                        const SizedBox(width: 7),
                        Text('FTL Nav Pilot', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.text)),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: p.accentSoft,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: p.accent.withValues(alpha: 0.45)),
                          ),
                          child: Text('Flutter GPU', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: p.accent)),
                        ),
                        const Spacer(),
                        if (activeProf != null)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            margin: const EdgeInsets.only(right: 8),
                            decoration: BoxDecoration(
                              color: p.surfaceAlt,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: p.border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.verified_user_rounded, size: 13, color: p.good),
                                const SizedBox(width: 5),
                                Text('${activeProf.name} · rev #${activeProf.revision}',
                                    style: TextStyle(fontSize: 11.5, color: p.text, fontWeight: FontWeight.w600)),
                              ],
                            ),
                          ),
                        IconButton(
                          icon: Icon(_alwaysOnTop ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                              size: 16, color: _alwaysOnTop ? p.accent : p.muted),
                          tooltip: isZh ? '窗口置顶' : 'Always on top',
                          onPressed: _togglePin,
                        ),
                        IconButton(
                          icon: Icon(Icons.refresh_rounded, size: 16, color: p.muted),
                          tooltip: isZh ? '刷新' : 'Refresh',
                          onPressed: () => _ctrl.refreshAll(),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                          ),
                          onPressed: () {
                            final s = ov?.settings;
                            if (s == null) return;
                            _ctrl.runAction(() => _ctrl.client.updateSettings(s.toJsonWith(language: isZh ? 'en' : 'zh-CN')));
                          },
                          child: Text(isZh ? 'EN' : '中文', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.text)),
                        ),
                      ],
                    ),
                  ),

                  // Body (Sidebar + Main View + Slide-Over Service Status Drawer)
                  Expanded(
                    child: Stack(
                      children: [
                        Row(
                          children: [
                            // Smooth Animated Collapsible Sidebar
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeOutCubic,
                              width: _sidebarCollapsed ? 60 : 176,
                              decoration: BoxDecoration(
                                color: p.surface,
                                border: Border(right: BorderSide(color: p.border)),
                              ),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                              child: Column(
                                children: [
                                  for (var i = 0; i < navItems.length; i++)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 4),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(10),
                                        onTap: () => setState(() => _tabIndex = i),
                                        child: AnimatedContainer(
                                          duration: const Duration(milliseconds: 160),
                                          height: 38,
                                          padding: EdgeInsets.symmetric(horizontal: _sidebarCollapsed ? 0 : 12),
                                          decoration: BoxDecoration(
                                            color: _tabIndex == i ? p.accentSoft : Colors.transparent,
                                            borderRadius: BorderRadius.circular(10),
                                            border: Border.all(
                                              color: _tabIndex == i ? p.accent.withValues(alpha: 0.45) : Colors.transparent,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisAlignment:
                                                _sidebarCollapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
                                            children: [
                                              Icon(
                                                navItems[i].$1,
                                                size: 18,
                                                color: _tabIndex == i ? p.accent : p.muted,
                                              ),
                                              if (!_sidebarCollapsed) ...[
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

                            // Main View Area
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.all(11),
                                child: Column(
                                  children: [
                                    if (_ctrl.errorMessage != null || _ctrl.infoMessage != null)
                                      Container(
                                        width: double.infinity,
                                        margin: const EdgeInsets.only(bottom: 8),
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                        decoration: BoxDecoration(
                                          color: (_ctrl.errorMessage != null ? p.danger : p.accent).withValues(alpha: 0.14),
                                          borderRadius: BorderRadius.circular(9),
                                          border: Border.all(color: _ctrl.errorMessage != null ? p.danger : p.accent),
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                _ctrl.errorMessage ?? _ctrl.infoMessage ?? '',
                                                style: TextStyle(fontSize: 12, color: p.text),
                                              ),
                                            ),
                                            InkWell(
                                              onTap: _ctrl.clearBanner,
                                              child: Icon(Icons.close_rounded, size: 15, color: p.muted),
                                            ),
                                          ],
                                        ),
                                      ),
                                    Expanded(
                                      child: _ctrl.initializing
                                          ? Center(
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  CircularProgressIndicator(color: p.accent),
                                                  const SizedBox(height: 12),
                                                  Text(isZh ? '正在连接 Rust pilot-core 核心…' : 'Connecting to Rust pilot-core…',
                                                      style: TextStyle(color: p.muted, fontSize: 13)),
                                                ],
                                              ),
                                            )
                                          : AnimatedSwitcher(
                                              duration: const Duration(milliseconds: 160),
                                              child: KeyedSubtree(
                                                key: ValueKey(_tabIndex),
                                                child: switch (_tabIndex) {
                                                  0 => DashboardPage(
                                                      palette: p,
                                                      ctrl: _ctrl,
                                                      onOpenProbeDrawer: () => setState(() => _probeDrawerOpen = true),
                                                      onNavigateTab: (i) => setState(() => _tabIndex = i),
                                                    ),
                                                  1 => ProxiesPage(palette: p, ctrl: _ctrl),
                                                  2 => ProfilesPage(palette: p, ctrl: _ctrl),
                                                  3 => RequestsPage(palette: p, ctrl: _ctrl),
                                                  4 => ToolsPage(palette: p, ctrl: _ctrl),
                                                  _ => SettingsPage(palette: p, ctrl: _ctrl),
                                                },
                                              ),
                                            ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),

                        // Silky Right-Side Slide-Over Service Status Drawer (13+ services)
                        if (_probeDrawerOpen)
                          Positioned.fill(
                            child: GestureDetector(
                              onTap: () => setState(() => _probeDrawerOpen = false),
                              child: Container(color: Colors.black.withValues(alpha: 0.42)),
                            ),
                          ),
                        AnimatedPositioned(
                          duration: const Duration(milliseconds: 240),
                          curve: Curves.easeOutCubic,
                          top: 0,
                          bottom: 0,
                          right: _probeDrawerOpen ? 0 : -430,
                          child: ServiceProbeDrawer(
                            palette: p,
                            ctrl: _ctrl,
                            onClose: () => setState(() => _probeDrawerOpen = false),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // 26px Native Desktop Bottom Status Bar
                  Container(
                    height: 26,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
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
                        Text(_ctrl.isRunning ? (isZh ? '运行中' : 'Running') : (isZh ? '已停止' : 'Stopped'),
                            style: TextStyle(fontSize: 11, color: p.text, fontWeight: FontWeight.w600)),
                        const SizedBox(width: 10),
                        Text('${ov?.engine.version ?? 'mihomo'} · :${ov?.settings.mixedPort ?? 17890}',
                            style: TextStyle(fontSize: 11, color: p.muted)),
                        if (ov?.engine.jobObjectActive ?? false) ...[
                          const SizedBox(width: 10),
                          Text('JobGuard', style: TextStyle(fontSize: 11, color: p.good, fontWeight: FontWeight.w600)),
                        ],
                        const Spacer(),
                        Text(
                          '↑ ${up.num} ${up.unit} · ↓ ${down.num} ${down.unit} · ${tel?.activeConnections ?? 0} ${isZh ? '连接' : 'conns'}',
                          style: TextStyle(fontSize: 11, color: p.muted, fontFeatures: const [FontFeature.tabularFigures()]),
                        ),
                        const Spacer(),
                        InkWell(
                          onTap: () => setState(() => _probeDrawerOpen = true),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            child: Text(
                              '${isZh ? '服务状态' : 'Services'} (${ov?.serviceProbesCatalog.where((e) => e.enabled).length ?? 13})',
                              style: TextStyle(fontSize: 11, color: p.accent, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        InkWell(
                          onTap: () => _showAboutDialog(ctx, p),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            child: Text(
                              'v${ov?.version ?? '0.1.0-alpha.4'} · Flutter',
                              style: TextStyle(fontSize: 11, color: p.muted, fontWeight: FontWeight.w600),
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
        ),
      ),
    );
  }
}
