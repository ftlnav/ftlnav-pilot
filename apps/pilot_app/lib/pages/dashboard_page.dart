import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models.dart';
import '../pilot_controller.dart';
import '../widgets/bento_magnet_grid.dart';
import '../widgets/geo_map_widget.dart';
import '../widgets/sparkline_card.dart';

class DashboardPage extends StatefulWidget {
  final PilotPalette palette;
  final PilotController ctrl;
  final VoidCallback onOpenProbeDrawer;
  final ValueChanged<int> onNavigateTab;

  const DashboardPage({
    super.key,
    required this.palette,
    required this.ctrl,
    required this.onOpenProbeDrawer,
    required this.onNavigateTab,
  });

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  static const List<String> _defaultTileOrder = [
    'status',
    'upload',
    'download',
    'mode',
    'system_proxy',
    'virtual_nic',
    'lan_ip',
    'profile',
    'service_health',
    'memory',
    'activity',
    'strategy_groups',
  ];

  int _activityTab = 0; // 0 live, 1 recent, 2 dns, 3 map
  bool _copiedLan = false;
  bool _editLayoutMode = false;
  List<String>? _localOrder;
  Set<String>? _localHidden;

  List<String> _effectiveOrder() {
    return _localOrder ?? widget.ctrl.overview?.settings.dashboardLayout ?? _defaultTileOrder;
  }

  Set<String> _effectiveHidden() {
    return _localHidden ?? (widget.ctrl.overview?.settings.hiddenCards.toSet() ?? <String>{});
  }

  void _persistLayout({List<String>? order, Set<String>? hidden, bool reset = false}) {
    setState(() {
      if (reset) {
        _localOrder = List<String>.from(_defaultTileOrder);
        _localHidden = <String>{};
      } else {
        if (order != null) _localOrder = order;
        if (hidden != null) _localHidden = hidden;
      }
    });
    final s = widget.ctrl.overview?.settings;
    if (s != null && widget.ctrl.client.isStarted) {
      final nextJson = reset
          ? s.toJsonWith(clearDashboardLayout: true, hiddenCards: const [])
          : s.toJsonWith(
              dashboardLayout: _effectiveOrder(),
              hiddenCards: _effectiveHidden().toList(),
            );
      unawaited(widget.ctrl.client.updateSettings(nextJson).then((_) => widget.ctrl.refreshAll()).catchError((_) {}));
    }
  }

  void _showQuickSwitchDialog(BuildContext context, ProxyNodeInfo group) {
    final p = widget.palette;
    final ctrl = widget.ctrl;
    final isZh = ctrl.isZh;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: p.border),
        ),
        title: Row(
          children: [
            Icon(Icons.layers_rounded, size: 18, color: p.accent),
            const SizedBox(width: 8),
            Text(group.name, style: TextStyle(color: p.text, fontSize: 16, fontWeight: FontWeight.w700)),
            const Spacer(),
            Text(
              isZh ? '点击节点立即切换' : 'Click to switch',
              style: TextStyle(color: p.muted, fontSize: 12),
            ),
          ],
        ),
        content: SizedBox(
          width: 460,
          height: 320,
          child: ListView.separated(
            itemCount: group.all.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
            itemBuilder: (_, idx) {
              final target = group.all[idx];
              final selected = group.now == target;
              final ms = ctrl.delayMap[target];
              return InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await ctrl.runAction(() => ctrl.client.selectProxy(group.name, target));
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: selected ? p.accentSoft : p.surfaceAlt,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: selected ? p.accent : p.border),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                        size: 16,
                        color: selected ? p.accent : p.muted,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          target,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                            color: p.text,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (ms != null && ms > 0)
                        Text(
                          '$ms ms',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: ms < 250 ? p.good : (ms < 700 ? p.warn : p.danger),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  void _showTunElevateDialog(BuildContext context) {
    final p = widget.palette;
    final ctrl = widget.ctrl;
    final isZh = ctrl.isZh;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
        title: Text(isZh ? '启用虚拟网卡 (TUN) 需要管理员权限' : 'Administrator Privilege Required',
            style: TextStyle(color: p.text, fontSize: 15.5, fontWeight: FontWeight.w700)),
        content: Text(
          isZh
              ? '启用 Windows Wintun 虚拟网卡模式需要 UAC 提权。点击下方按钮将以管理员权限重新启动核心。'
              : 'Windows Wintun TUN mode requires UAC elevation.',
          style: TextStyle(color: p.muted, fontSize: 13),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(isZh ? '取消' : 'Cancel')),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: p.accent),
            onPressed: () {
              Navigator.of(ctx).pop();
              ctrl.runAction(() => ctrl.client.relaunchElevated());
            },
            icon: const Icon(Icons.shield_rounded, size: 15),
            label: Text(isZh ? 'UAC 提权重启' : 'Elevate (UAC)'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final ctrl = widget.ctrl;
    final ov = ctrl.overview;
    final isZh = ctrl.isZh;
    final isRunning = ctrl.isRunning;
    final tel = ov?.telemetry;
    final up = splitRate(tel?.uploadBps ?? 0);
    final down = splitRate(tel?.downloadBps ?? 0);
    final peakUp = splitRate(tel?.peakUploadBps ?? 0);
    final peakDown = splitRate(tel?.peakDownloadBps ?? 0);
    final upPts = (tel?.series ?? const <RateSample>[]).map((s) => s.uploadBps).toList();
    final downPts = (tel?.series ?? const <RateSample>[]).map((s) => s.downloadBps).toList();
    final exitInfo = ov?.exitIp;
    final activeProfile = ov?.activeProfile;
    final proxyGroups = ctrl.proxies.where((g) => g.all.isNotEmpty).toList();

    // Pinned 3 service probes for Row 3C
    final catalog = ov?.serviceProbesCatalog ?? const <ServiceProbeEntry>[];
    final resById = {for (final r in (ov?.serviceProbes ?? const <ServiceProbeResult>[])) r.id: r};
    final pinned = catalog.where((e) => e.enabled && e.pinned).toList();
    final cardProbes = (pinned.isNotEmpty ? pinned : catalog.where((e) => e.enabled).toList()).take(3).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 820) {
          return _buildMobileDashboard(
            context: context,
            p: p,
            ctrl: ctrl,
            ov: ov,
            isZh: isZh,
            isRunning: isRunning,
            up: up,
            down: down,
            peakUp: peakUp,
            peakDown: peakDown,
            upPts: upPts,
            downPts: downPts,
            exitInfo: exitInfo,
            activeProfile: activeProfile,
            proxyGroups: proxyGroups,
            cardProbes: cardProbes,
            resById: resById,
            tel: tel,
          );
        }
        final tiles = <BentoMagnetTile>[
          BentoMagnetTile(
            id: 'status',
            labelZh: '状态与开关',
            labelEn: 'Status',
            colSpan: 6,
            minHeight: 152,
            builder: (_, __) => BentoCard(
              palette: p,
              gradient: RadialGradient(
                center: const Alignment(0.75, -0.35),
                radius: 1.05,
                colors: [
                  p.accent.withValues(alpha: p.isLight ? 0.12 : 0.22),
                  p.surface,
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.monitor_heart_rounded, size: 14, color: p.accent),
                            const SizedBox(width: 6),
                            Text(isZh ? '状态' : 'Status', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.muted)),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: (isRunning ? p.good : p.muted).withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: isRunning ? p.good : p.muted,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    isRunning ? (isZh ? '运行中' : 'Running') : (isZh ? '已停止' : 'Stopped'),
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: isRunning ? p.good : p.muted),
                                  ),
                                ],
                              ),
                            ),
                            const Spacer(),
                            _exitModeToggle(p, ctrl, isZh),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                              decoration: BoxDecoration(
                                color: p.surfaceAlt,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: p.border),
                              ),
                              child: Text(
                                exitInfo?.countryCode ?? (isRunning ? 'OK' : '--'),
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.accent),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                exitInfo?.ip ??
                                    (isRunning
                                        ? '127.0.0.1:${ov?.engine.mixedPort ?? 17890}'
                                        : (isZh ? '已停止' : 'Stopped')),
                                style: TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  color: p.isHud ? p.accent : p.text,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const Spacer(),
                        Row(
                          children: [
                            _metaBlock(p, isZh ? '运行时长' : 'Uptime', formatUptime(ov?.engine.uptimeSecs ?? 0)),
                            const SizedBox(width: 24),
                            Expanded(
                              child: _metaBlock(
                                p,
                                isZh ? '组织 / 节点' : 'Org / Outpost',
                                exitInfo?.org ?? (activeProfile?.name ?? '—'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: ctrl.busy
                          ? null
                          : () => ctrl.runAction(() => isRunning ? ctrl.client.stopEngine() : ctrl.client.startEngine()),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutBack,
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(p.isHud ? 12 : 22),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: isRunning
                                ? [p.accent, const Color(0xFF6366F1)]
                                : [const Color(0xFF2563EB), const Color(0xFF3B82F6)],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: p.accent.withValues(alpha: 0.42),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          child: Icon(
                            isRunning ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            key: ValueKey(isRunning),
                            color: Colors.white,
                            size: 32,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                ],
              ),
            ),
          ),
          BentoMagnetTile(
            id: 'upload',
            labelZh: '上传速率',
            labelEn: 'Upload',
            colSpan: 3,
            minHeight: 152,
            builder: (_, __) => SparklineStatCard(
              palette: p,
              icon: Icons.arrow_upward_rounded,
              label: isZh ? '上传' : 'Upload',
              peakLabel: '${isZh ? '峰值' : 'Peak'} ${peakUp.num} ${peakUp.unit}',
              valueNum: up.num,
              valueUnit: up.unit,
              subtext: '${isZh ? '累计' : 'Total'} ${formatBytes(tel?.uploadTotalBytes ?? 0)}',
              points: upPts,
              lineColor: const Color(0xFF3B82F6),
            ),
          ),
          BentoMagnetTile(
            id: 'download',
            labelZh: '下载速率',
            labelEn: 'Download',
            colSpan: 3,
            minHeight: 152,
            builder: (_, __) => SparklineStatCard(
              palette: p,
              icon: Icons.arrow_downward_rounded,
              label: isZh ? '下载' : 'Download',
              peakLabel: '${isZh ? '峰值' : 'Peak'} ${peakDown.num} ${peakDown.unit}',
              valueNum: down.num,
              valueUnit: down.unit,
              subtext: '${isZh ? '累计' : 'Total'} ${formatBytes(tel?.downloadTotalBytes ?? 0)}',
              points: downPts,
              lineColor: const Color(0xFF38BDF8),
            ),
          ),
          BentoMagnetTile(
            id: 'mode',
            labelZh: '出站模式',
            labelEn: 'Outbound Mode',
            colSpan: 6,
            minHeight: 60,
            builder: (_, __) => BentoCard(
              palette: p,
              padding: const EdgeInsets.fromLTRB(13, 8, 28, 8),
              child: Row(
                children: [
                  Icon(Icons.alt_route_rounded, size: 16, color: p.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(isZh ? '出站模式' : 'Outbound Mode',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.text)),
                  ),
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: p.surfaceAlt,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: p.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final opt in [
                          ('rule', isZh ? '规则' : 'Rule', Icons.list_alt_rounded),
                          ('global', isZh ? '全局' : 'Global', Icons.public_rounded),
                          ('direct', isZh ? '直连' : 'Direct', Icons.call_made_rounded),
                        ])
                          _modeSegment(p, ctrl, opt.$1, opt.$2, opt.$3),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          BentoMagnetTile(
            id: 'system_proxy',
            labelZh: '系统代理',
            labelEn: 'System Proxy',
            colSpan: 3,
            minHeight: 60,
            builder: (_, __) => _toggleTile(
              p: p,
              icon: Icons.hub_rounded,
              title: isZh ? '系统代理' : 'System Proxy',
              subtitle: (ov?.systemProxy.guardedDisabled ?? false)
                  ? (isZh ? '测试保护禁用' : 'Test Guarded')
                  : '${isZh ? '端口' : 'Port'} ${ov?.settings.mixedPort ?? 17890}',
              checked: ov?.systemProxy.enabledByPilot ?? false,
              disabled: ctrl.busy || (ov?.systemProxy.guardedDisabled ?? false),
              onChanged: (v) => ctrl.runAction(() => ctrl.client.setSystemProxy(v)),
            ),
          ),
          BentoMagnetTile(
            id: 'virtual_nic',
            labelZh: '虚拟网卡',
            labelEn: 'Virtual NIC',
            colSpan: 3,
            minHeight: 60,
            builder: (_, __) => _toggleTile(
              p: p,
              icon: Icons.shield_rounded,
              title: isZh ? '虚拟网卡' : 'Virtual NIC',
              subtitle: (ov?.settings.tunEnabled ?? false)
                  ? (isZh ? '运行中 (Wintun)' : 'Active (Wintun)')
                  : (ov?.tunAdminAvailable ?? false)
                      ? (isZh ? '已关闭' : 'Off')
                      : (isZh ? '需 UAC 提权' : 'UAC Required'),
              checked: ov?.settings.tunEnabled ?? false,
              disabled: ctrl.busy,
              onChanged: (v) {
                if (v && !(ov?.tunAdminAvailable ?? false)) {
                  _showTunElevateDialog(context);
                  return;
                }
                ctrl.runAction(() => ctrl.client.setTun(v));
              },
            ),
          ),
          BentoMagnetTile(
            id: 'lan_ip',
            labelZh: '内网 IP',
            labelEn: 'LAN IP',
            colSpan: 3,
            minHeight: 148,
            builder: (_, __) => BentoCard(
              palette: p,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.wifi_rounded, size: 14, color: p.accent),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(isZh ? '内网 IP' : 'LAN IP',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.muted)),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: ov?.lanIp ?? '127.0.0.1'));
                          setState(() => _copiedLan = true);
                          Future.delayed(const Duration(seconds: 2), () {
                            if (mounted) setState(() => _copiedLan = false);
                          });
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: Icon(_copiedLan ? Icons.check_rounded : Icons.copy_rounded, size: 14, color: _copiedLan ? p.good : p.muted),
                        ),
                      ),
                      const SizedBox(width: 18),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    ov?.lanIp ?? '127.0.0.1',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: p.isHud ? p.accent : p.text,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      color: p.surfaceAlt,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: p.border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(isZh ? '局域网代理' : 'LAN Proxy',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.text)),
                              Text('${isZh ? '端口' : 'Port'} ${ov?.settings.mixedPort ?? 17890}',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 10, color: p.muted)),
                            ],
                          ),
                        ),
                        SizedBox(
                          height: 26,
                          width: 42,
                          child: Transform.scale(
                            scale: 0.72,
                            child: Switch(
                              value: ov?.settings.allowLan ?? false,
                              activeTrackColor: p.accent,
                              onChanged: ctrl.busy ? null : (v) => ctrl.runAction(() => ctrl.client.setAllowLan(v)),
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
          BentoMagnetTile(
            id: 'profile',
            labelZh: '订阅配置',
            labelEn: 'Profile',
            colSpan: 3,
            minHeight: 148,
            builder: (_, __) => BentoCard(
              palette: p,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.description_rounded, size: 14, color: p.accent),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(isZh ? '配置' : 'Profile',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.muted)),
                      ),
                      if (activeProfile != null &&
                          (activeProfile.kind == 'paired_hub' || activeProfile.kind == 'clash_subscription_url'))
                        InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: ctrl.busy ? null : () => ctrl.runAction(() => ctrl.client.syncProfile(activeProfile.id)),
                          child: Padding(
                            padding: const EdgeInsets.all(3),
                            child: Icon(Icons.refresh_rounded, size: 14, color: p.muted),
                          ),
                        ),
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => widget.onNavigateTab(2),
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: Icon(Icons.chevron_right_rounded, size: 16, color: p.muted),
                        ),
                      ),
                      const SizedBox(width: 18),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    activeProfile?.name ?? (isZh ? '未配置' : 'None'),
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.text),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Expanded(
                        child: Text(formatAge(activeProfile?.updatedAt ?? 0, isZh),
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: p.muted)),
                      ),
                      Text(
                        activeProfile?.kind == 'paired_hub'
                            ? '${isZh ? '原生配对' : 'Paired'} #${activeProfile!.revision}'
                            : (activeProfile?.kind ?? '—'),
                        style: TextStyle(fontSize: 11, color: p.accent, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _statCol(p, '${activeProfile?.groupCount ?? proxyGroups.length}', isZh ? '策略组' : 'Groups'),
                      _statCol(p, '${activeProfile?.proxyCount ?? 0}', isZh ? '代理' : 'Proxies'),
                      _statCol(p, '${activeProfile?.ruleCount ?? 0}', isZh ? '规则' : 'Rules'),
                    ],
                  ),
                ],
              ),
            ),
          ),
          BentoMagnetTile(
            id: 'service_health',
            labelZh: '服务状态',
            labelEn: 'Service Health',
            colSpan: 3,
            minHeight: 148,
            builder: (_, __) => BentoCard(
              palette: p,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.verified_user_rounded, size: 14, color: p.accent),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(isZh ? '服务状态' : 'Service Health',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.muted)),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: ctrl.probingServices ? null : () => ctrl.refreshProbes(),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(Icons.bolt_rounded, size: 14, color: p.accent),
                        ),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: widget.onOpenProbeDrawer,
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(Icons.chevron_right_rounded, size: 16, color: p.muted),
                        ),
                      ),
                      const SizedBox(width: 18),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        for (final item in cardProbes)
                          InkWell(
                            borderRadius: BorderRadius.circular(7),
                            onTap: widget.onOpenProbeDrawer,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: p.surfaceAlt,
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(color: p.border.withValues(alpha: 0.7)),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(item.name,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.text)),
                                  ),
                                  Builder(builder: (_) {
                                    final r = resById[item.id];
                                    if (r == null) {
                                      return Text(isZh ? '待检测' : 'Pending', style: TextStyle(fontSize: 10.5, color: p.muted));
                                    }
                                    if (!r.ok) {
                                      return Text(isZh ? '检测失败' : 'Failed', style: TextStyle(fontSize: 10.5, color: p.danger, fontWeight: FontWeight.w600));
                                    }
                                    return Text(
                                      '${r.latencyMs ?? 0} ms',
                                      style: TextStyle(fontSize: 11, color: p.good, fontWeight: FontWeight.w700),
                                    );
                                  }),
                                ],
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
          BentoMagnetTile(
            id: 'memory',
            labelZh: '内存信息',
            labelEn: 'Memory',
            colSpan: 3,
            minHeight: 148,
            builder: (_, __) => BentoCard(
              palette: p,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.memory_rounded, size: 14, color: p.accent),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(isZh ? '内存信息' : 'Memory',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.muted)),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => widget.onNavigateTab(4),
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: Icon(Icons.chevron_right_rounded, size: 16, color: p.muted),
                        ),
                      ),
                      const SizedBox(width: 18),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    formatMb(ov?.memory.totalBytes ?? 0),
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: p.isHud ? p.accent : p.text,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: SizedBox(
                      height: 7,
                      child: Row(
                        children: [
                          Expanded(
                            flex: ((ov?.memory.appBytes ?? 1) ~/ 1024).clamp(1, 1000000),
                            child: Container(color: const Color(0xFF3B82F6)),
                          ),
                          Expanded(
                            flex: ((ov?.memory.coreBytes ?? 0) ~/ 1024).clamp(0, 1000000),
                            child: Container(color: const Color(0xFF1D4ED8)),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text('${isZh ? '应用' : 'App'} ${formatMb(ov?.memory.appBytes ?? 0)}',
                          style: TextStyle(fontSize: 11, color: p.muted)),
                      const Spacer(),
                      Text('${isZh ? '内核' : 'Core'} ${formatMb(ov?.memory.coreBytes ?? 0)}',
                          style: TextStyle(fontSize: 11, color: p.muted)),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    'P:${tel?.proxyConns ?? 0} · D:${tel?.directConns ?? 0} · R:${tel?.rejectConns ?? 0}',
                    style: TextStyle(fontSize: 11, color: p.muted, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ],
              ),
            ),
          ),
          BentoMagnetTile(
            id: 'activity',
            labelZh: '实时连接与地图',
            labelEn: 'Activity & Map',
            colSpan: 8,
            minHeight: 220,
            expandVertical: true,
            builder: (_, __) => BentoCard(
              palette: p,
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              _actTab(p, 0, '${tel?.activeConnections ?? 0} ${isZh ? '实时连接' : 'Live'}'),
                              const SizedBox(width: 6),
                              _actTab(p, 1, '${tel?.totalRequests ?? 0} ${isZh ? '最近请求' : 'Recent'}'),
                              const SizedBox(width: 6),
                              _actTab(p, 2, '${tel?.dnsQueriesTotal ?? 0} ${isZh ? 'DNS查询' : 'DNS'}'),
                              const SizedBox(width: 6),
                              _actTab(p, 3, isZh ? '双跳地图' : 'Geo Map'),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: p.surfaceAlt,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: p.border),
                        ),
                        child: Text(
                          'TCP ${tel?.tcpConnections ?? 0} · UDP ${tel?.udpConnections ?? 0}',
                          style: TextStyle(fontSize: 11, color: p.muted),
                        ),
                      ),
                      const SizedBox(width: 22),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: _buildActivityContent(p, tel, isZh),
                  ),
                ],
              ),
            ),
          ),
          BentoMagnetTile(
            id: 'strategy_groups',
            labelZh: '策略组速切',
            labelEn: 'Strategy Groups',
            colSpan: 4,
            minHeight: 220,
            expandVertical: true,
            builder: (_, __) => BentoCard(
              palette: p,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.layers_rounded, size: 14, color: p.accent),
                      const SizedBox(width: 6),
                      Text(isZh ? '策略组' : 'Groups', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.muted)),
                      const SizedBox(width: 6),
                      Text('${proxyGroups.length}', style: TextStyle(fontSize: 11.5, color: p.accent, fontWeight: FontWeight.w700)),
                      const Spacer(),
                      InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => widget.onNavigateTab(1),
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: Icon(Icons.chevron_right_rounded, size: 16, color: p.muted),
                        ),
                      ),
                      const SizedBox(width: 18),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: proxyGroups.isEmpty
                        ? Center(
                            child: Text(
                              isZh ? '启动内核后显示策略组' : 'Start core to view groups',
                              style: TextStyle(fontSize: 12, color: p.muted),
                            ),
                          )
                        : GridView.builder(
                            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              mainAxisSpacing: 8,
                              crossAxisSpacing: 8,
                              childAspectRatio: 2.35,
                            ),
                            itemCount: proxyGroups.length,
                            itemBuilder: (ctx, idx) {
                              final g = proxyGroups[idx];
                              return InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => _showQuickSwitchDialog(ctx, g),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                  decoration: BoxDecoration(
                                    color: p.surfaceAlt,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: p.border),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 26,
                                        height: 26,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: p.accentSoft,
                                          borderRadius: BorderRadius.circular(7),
                                        ),
                                        child: Text(
                                          g.name.isNotEmpty ? g.name[0].toUpperCase() : 'G',
                                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: p.accent),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            Text(g.name,
                                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.text),
                                                overflow: TextOverflow.ellipsis),
                                            Text(g.now ?? '—',
                                                style: TextStyle(fontSize: 10.5, color: p.muted),
                                                overflow: TextOverflow.ellipsis),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ];

        return BentoMagnetGrid(
          palette: p,
          isZh: isZh,
          tiles: tiles,
          order: _effectiveOrder(),
          hiddenIds: _effectiveHidden(),
          editMode: _editLayoutMode,
          onReorder: (next) => _persistLayout(order: next),
          onToggleHide: (id) {
            final next = Set<String>.from(_effectiveHidden());
            if (!next.remove(id)) next.add(id);
            _persistLayout(hidden: next);
          },
          onToggleEditMode: () => setState(() => _editLayoutMode = !_editLayoutMode),
          onResetLayout: () => _persistLayout(reset: true),
        );
      },
    );
  }
  Widget _buildActivityContent(PilotPalette p, TelemetrySnapshot? tel, bool isZh) {
    if (_activityTab == 3) {
      return GeoFlowMapWidget(
        palette: p,
        nodes: tel?.geoNodes ?? const [],
        arcs: tel?.geoArcs ?? const [],
        isZh: isZh,
      );
    }
    if (_activityTab == 2) {
      final list = tel?.dnsQueries ?? const <DnsQueryRecord>[];
      if (list.isEmpty) {
        return Center(
          child: Text(
            isZh ? '在设置中开启实时 DNS 日志捕获后显示查询记录' : 'Enable DNS capture in Settings to observe live queries',
            style: TextStyle(fontSize: 12, color: p.muted),
          ),
        );
      }
      return ListView.builder(
        itemCount: list.length,
        itemExtent: 28,
        itemBuilder: (_, idx) {
          final d = list[idx];
          return Row(
            children: [
              SizedBox(width: 50, child: Text(d.qtype, style: TextStyle(fontSize: 11.5, color: p.accent, fontWeight: FontWeight.w600))),
              Expanded(flex: 2, child: Text(d.domain, style: TextStyle(fontSize: 12, color: p.text), overflow: TextOverflow.ellipsis)),
              Expanded(child: Text(d.answer, style: TextStyle(fontSize: 11.5, color: p.muted), overflow: TextOverflow.ellipsis)),
            ],
          );
        },
      );
    }

    final rows = _activityTab == 0
        ? (tel?.connections.where((c) => c.active).toList() ?? const <ConnectionRecord>[])
        : (tel?.recentRequests.isNotEmpty == true ? tel!.recentRequests : (tel?.connections ?? const <ConnectionRecord>[]));

    if (rows.isEmpty) {
      return Center(
        child: Text(
          isZh ? '暂无活动连接记录（启动内核并发起请求后实时显示）' : 'No active connections yet',
          style: TextStyle(fontSize: 12, color: p.muted),
        ),
      );
    }
    return ListView.builder(
      itemCount: rows.length.clamp(0, 60),
      itemExtent: 30,
      itemBuilder: (_, idx) {
        final r = rows[idx];
        final dispColor = r.disposition == 'PROXY'
            ? p.good
            : r.disposition == 'REJECT'
                ? p.danger
                : p.accent;
        return Container(
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.border.withValues(alpha: 0.35)))),
          child: Row(
            children: [
              SizedBox(
                width: 110,
                child: Text(
                  r.processName.isEmpty ? 'loopback' : r.processName,
                  style: TextStyle(fontSize: 11.5, color: p.muted),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  r.destinationPort.isNotEmpty ? '${r.host}:${r.destinationPort}' : r.host,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.text),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SizedBox(
                width: 110,
                child: Text(
                  r.exitNode,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: dispColor),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SizedBox(
                width: 72,
                child: Text(
                  '↓ ${formatBytes(r.downloadBytes)}',
                  textAlign: TextAlign.right,
                  style: TextStyle(fontSize: 11, color: p.muted, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ),
              SizedBox(
                width: 72,
                child: Text(
                  '↑ ${formatBytes(r.uploadBytes)}',
                  textAlign: TextAlign.right,
                  style: TextStyle(fontSize: 11, color: p.muted, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _actTab(PilotPalette p, int idx, String label) {
    final active = _activityTab == idx;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: () => setState(() => _activityTab = idx),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? p.accent : p.surfaceAlt,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: active ? p.accent : p.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: active ? (p.isHud ? const Color(0xFF04101A) : Colors.white) : p.text,
          ),
        ),
      ),
    );
  }

  Widget _exitModeToggle(PilotPalette p, PilotController ctrl, bool isZh) {
    final mode = ctrl.overview?.settings.exitIpMode ?? 'proxy';
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: p.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final opt in [('proxy', isZh ? '代理出口' : 'Proxy'), ('direct', isZh ? '直连出口' : 'Direct')])
            InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => ctrl.refreshExitIp(mode: opt.$1),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                decoration: BoxDecoration(
                  color: mode == opt.$1 ? p.accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  opt.$2,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: mode == opt.$1 ? Colors.white : p.muted,
                  ),
                ),
              ),
            ),
          InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: ctrl.probingExit ? null : () => ctrl.refreshExitIp(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              child: Icon(Icons.refresh_rounded, size: 13, color: p.muted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _modeSegment(PilotPalette p, PilotController ctrl, String id, String label, IconData icon) {
    final active = (ctrl.overview?.settings.routingMode ?? 'rule') == id;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: ctrl.busy ? null : () => ctrl.runAction(() => ctrl.client.setRoutingMode(id)),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 170),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: active ? p.accent : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(icon, size: 13, color: active ? (p.isHud ? const Color(0xFF04101A) : Colors.white) : p.muted),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: active ? (p.isHud ? const Color(0xFF04101A) : Colors.white) : p.text,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toggleTile({
    required PilotPalette p,
    required IconData icon,
    required String title,
    required String subtitle,
    required bool checked,
    required bool disabled,
    required ValueChanged<bool> onChanged,
  }) {
    return BentoCard(
      palette: p,
      padding: const EdgeInsets.fromLTRB(12, 6, 26, 6),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: checked ? p.accentSoft : p.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 17, color: checked ? p.accent : p.muted),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(title, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.text), overflow: TextOverflow.ellipsis),
                Text(subtitle, style: TextStyle(fontSize: 11, color: p.muted), overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          Transform.scale(
            scale: 0.84,
            child: Switch(
              value: checked,
              activeTrackColor: p.accent,
              onChanged: disabled ? null : onChanged,
            ),
          ),
        ],
      ),
    );
  }

  Widget _metaBlock(PilotPalette p, String label, String value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 10.5, color: p.muted)),
          const SizedBox(height: 1),
          Text(
            value,
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.text, fontFeatures: const [FontFeature.tabularFigures()]),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      );

  Widget _statCol(PilotPalette p, String numText, String label) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(numText, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.text)),
          Text(label, style: TextStyle(fontSize: 10.5, color: p.muted)),
        ],
      );

  Widget _buildMobileDashboard({
    required BuildContext context,
    required PilotPalette p,
    required PilotController ctrl,
    required PilotOverview? ov,
    required bool isZh,
    required bool isRunning,
    required ({String num, String unit}) up,
    required ({String num, String unit}) down,
    required ({String num, String unit}) peakUp,
    required ({String num, String unit}) peakDown,
    required List<double> upPts,
    required List<double> downPts,
    required ExitIpInfo? exitInfo,
    required ProfileEntry? activeProfile,
    required List<ProxyNodeInfo> proxyGroups,
    required List<ServiceProbeEntry> cardProbes,
    required Map<String, ServiceProbeResult> resById,
    required TelemetrySnapshot? tel,
  }) {
    final vpnOn = Platform.isAndroid ? ctrl.androidVpnActive : (ov?.settings.tunEnabled ?? false);
    return ListView(
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        // Mobile Hero Status + Tactile Connect Button
        BentoCard(
          palette: p,
          gradient: RadialGradient(
            center: const Alignment(0.8, -0.4),
            radius: 1.1,
            colors: [p.accent.withValues(alpha: p.isLight ? 0.14 : 0.24), p.surface],
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isRunning || vpnOn
                          ? (isZh ? '已连接 · ${ov?.settings.routingMode.toUpperCase() ?? 'RULE'}' : 'CONNECTED · ${ov?.settings.routingMode.toUpperCase() ?? 'RULE'}')
                          : (isZh ? '待机 · 点击启动代理' : 'STANDBY · TAP TO START'),
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: isRunning || vpnOn ? p.good : p.muted),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      exitInfo?.ip ?? (activeProfile?.name ?? (isZh ? '未选择配置' : 'No Active Profile')),
                      style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: p.text),
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${exitInfo?.org ?? (isZh ? '进程内 Rust FFI 核心' : 'In-Process Rust FFI Core')} · ${formatUptime(ov?.engine.uptimeSecs ?? 0)}',
                      style: TextStyle(fontSize: 11.5, color: p.muted),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              GestureDetector(
                onTap: ctrl.busy
                    ? null
                    : () {
                        if (Platform.isAndroid) {
                          ctrl.toggleAndroidVpn(!vpnOn);
                        } else {
                          ctrl.runAction(() => isRunning ? ctrl.client.stopEngine() : ctrl.client.startEngine());
                        }
                      },
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    gradient: LinearGradient(colors: [p.accent, const Color(0xFF6366F1)]),
                  ),
                  child: Icon(
                    (isRunning || vpnOn) ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 28,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // 2-col Upload / Download Sparklines
        SizedBox(
          height: 132,
          child: Row(
            children: [
              Expanded(
                child: SparklineStatCard(
                  palette: p,
                  icon: Icons.arrow_upward_rounded,
                  label: isZh ? '上传' : 'Up',
                  peakLabel: '${peakUp.num} ${peakUp.unit}',
                  valueNum: up.num,
                  valueUnit: up.unit,
                  subtext: formatBytes(tel?.uploadTotalBytes ?? 0),
                  points: upPts,
                  lineColor: const Color(0xFF3B82F6),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SparklineStatCard(
                  palette: p,
                  icon: Icons.arrow_downward_rounded,
                  label: isZh ? '下载' : 'Down',
                  peakLabel: '${peakDown.num} ${peakDown.unit}',
                  valueNum: down.num,
                  valueUnit: down.unit,
                  subtext: formatBytes(tel?.downloadTotalBytes ?? 0),
                  points: downPts,
                  lineColor: const Color(0xFF38BDF8),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Outbound Mode Segmented Strip
        BentoCard(
          palette: p,
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              for (final m in [
                ('rule', isZh ? '规则' : 'Rule'),
                ('global', isZh ? '全局' : 'Global'),
                ('direct', isZh ? '直连' : 'Direct'),
              ])
                Expanded(
                  child: GestureDetector(
                    onTap: () => ctrl.runAction(() => ctrl.client.setRoutingMode(m.$1)),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: (ov?.settings.routingMode ?? 'rule') == m.$1 ? p.accent : Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        m.$2,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: (ov?.settings.routingMode ?? 'rule') == m.$1 ? Colors.white : p.muted,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Android VpnService / TUN Toggle Card
        BentoCard(
          palette: p,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.vpn_lock_rounded, size: 18, color: vpnOn ? p.good : p.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      Platform.isAndroid ? (isZh ? 'Android VPN 隧道 (VpnService)' : 'Android VPN Tunnel') : (isZh ? '虚拟网卡 (TUN)' : 'TUN Mode'),
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.text),
                    ),
                    Text(
                      vpnOn ? (isZh ? '全机流量保护已开启' : 'System-wide TUN active') : (isZh ? '点击授权并接管设备流量' : 'Tap to authorize & route device traffic'),
                      style: TextStyle(fontSize: 11, color: p.muted),
                    ),
                  ],
                ),
              ),
              Switch(
                value: vpnOn,
                activeTrackColor: p.accent,
                onChanged: (v) {
                  if (Platform.isAndroid) {
                    ctrl.toggleAndroidVpn(v);
                  } else if (v && !(ov?.tunAdminAvailable ?? false)) {
                    _showTunElevateDialog(context);
                  } else {
                    ctrl.runAction(() => ctrl.client.setTun(v));
                  }
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Service Probes Preview Card (opens 13+ Synced Drawer)
        InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: widget.onOpenProbeDrawer,
          child: BentoCard(
            palette: p,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.monitor_heart_outlined, size: 15, color: p.accent),
                    const SizedBox(width: 6),
                    Text(isZh ? '服务状态 (${ov?.serviceProbesCatalog.length ?? 13} 项多端同步)' : 'Service Health (${ov?.serviceProbesCatalog.length ?? 13})',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.text)),
                    const Spacer(),
                    Icon(Icons.chevron_right_rounded, size: 18, color: p.muted),
                  ],
                ),
                const SizedBox(height: 8),
                for (final item in cardProbes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: resById[item.id] == null
                                ? p.muted
                                : (resById[item.id]!.ok ? p.good : p.danger),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(item.name, style: TextStyle(fontSize: 12, color: p.text))),
                        Text(
                          resById[item.id] == null
                              ? (isZh ? '待检测' : 'Pending')
                              : (resById[item.id]!.ok ? '${resById[item.id]!.latencyMs ?? 0} ms' : (isZh ? '失败' : 'Fail')),
                          style: TextStyle(fontSize: 11.5, color: p.muted),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        // 2D / 3D Live Solar GeoFlowMap Card
        SizedBox(
          height: 220,
          child: BentoCard(
            palette: p,
            child: GeoFlowMapWidget(
              palette: p,
              nodes: tel?.geoNodes ?? const [],
              arcs: tel?.geoArcs ?? const [],
              isZh: isZh,
            ),
          ),
        ),
      ],
    );
  }
}
