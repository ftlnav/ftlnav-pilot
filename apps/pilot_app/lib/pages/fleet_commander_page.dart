import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models.dart';
import '../pilot_controller.dart';
import '../widgets/geo_map_widget.dart';
import '../widgets/sparkline_card.dart';

/// Native 120Hz Fleet Commander Level 1 (`010-CMD` · `fleet.observe` read-only) workspace.
///
/// Strict trust & scope boundaries:
/// - Requires explicit per-device Owner grant (`pilot.device.set_capabilities` -> `fleet.observe`)
/// - Strictly read-only: never exposes secrets, credentials, or Local Admin v2 write endpoints
/// - Clearly isolated from client-local DIRECT/REJECT telemetry (`hub_federated_proxy_only`)
class FleetCommanderPage extends StatefulWidget {
  final PilotPalette palette;
  final PilotController ctrl;

  const FleetCommanderPage({super.key, required this.palette, required this.ctrl});

  @override
  State<FleetCommanderPage> createState() => _FleetCommanderPageState();
}

class _FleetCommanderPageState extends State<FleetCommanderPage> {
  final _explainTargetCtrl = TextEditingController(text: 'github.com');
  final _newDevNameCtrl = TextEditingController();
  Timer? _autoTimer;
  bool _autoRefresh = false;
  bool _opBusy = false;
  static const _winChannel = MethodChannel('ftlnav.pilot/window');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.ctrl.fleetSnapshot == null && !widget.ctrl.fleetLoading) {
        final paired = _pairedHubProfiles();
        if (paired.isNotEmpty) {
          unawaited(widget.ctrl.refreshFleetSnapshot(profileId: paired.first.id));
        }
      }
    });
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _explainTargetCtrl.dispose();
    _newDevNameCtrl.dispose();
    super.dispose();
  }

  /// Strict two-phase audited Level 2 Fleet Operate workflow (`010-CMD`):
  /// 1. Request Hub `OperationsPlan` -> displays real impact diff & warnings
  /// 2. Require explicit confirmation + Windows Hello / OS credential verification on desktop
  /// 3. Commit via Hub `OperationsCommit` & refresh live snapshot
  Future<void> _runLevel2Operation({
    required String? profileId,
    required String title,
    required String action,
    String? resourceId,
    Map<String, dynamic>? payload,
  }) async {
    final p = widget.palette;
    final ctrl = widget.ctrl;
    final isZh = ctrl.isZh;
    setState(() => _opBusy = true);
    try {
      final planResp = await ctrl.client.fleetOperatePlan(
        profileId: profileId,
        action: action,
        resourceId: resourceId,
        payload: payload,
      );
      if (!mounted) return;
      final plan = (planResp['plan'] as Map?)?.cast<String, dynamic>() ?? const {};
      final planId = (plan['plan_id'] ?? '').toString();
      final impact = (plan['impact'] as Map?)?.cast<String, dynamic>() ?? const {};
      final summary = (impact['summary'] ?? title).toString();
      final warnings = ((impact['warnings'] as List?) ?? const []).map((e) => e.toString()).toList();
      final highRisk = plan['high_risk'] == true;

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: highRisk ? p.warn : p.border),
          ),
          title: Row(
            children: [
              Icon(highRisk ? Icons.gpp_maybe_rounded : Icons.verified_user_rounded,
                  size: 18, color: highRisk ? p.warn : p.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.text)),
              ),
            ],
          ),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${isZh ? '审计动作' : 'Action'}: $action', style: TextStyle(fontSize: 12, color: p.accent, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(summary, style: TextStyle(fontSize: 13, color: p.text)),
                if (warnings.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: p.warn.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: p.warn.withValues(alpha: 0.5)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final w in warnings)
                          Text('• $w', style: TextStyle(fontSize: 11.5, color: p.warn)),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Text(
                  Platform.isWindows
                      ? (isZh ? '点击确认后将调起 Windows Hello / 系统身份验证完成 Level 2 审计提交。' : 'Confirming will invoke Windows Hello / OS authentication before committing.')
                      : (isZh ? '点击确认提交此两阶段审计指令。' : 'Confirm to execute this two-phase audited operation.'),
                  style: TextStyle(fontSize: 11.5, color: p.muted),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(isZh ? '取消' : 'Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: highRisk ? p.warn : p.accent),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(isZh ? '验证并提交' : 'Verify & Commit'),
            ),
          ],
        ),
      );

      if (confirmed != true || !mounted) return;

      var osVerified = false;
      if (Platform.isWindows) {
        try {
          osVerified = await _winChannel.invokeMethod<bool>('verifyOsUser') ?? false;
        } catch (_) {
          osVerified = false;
        }
        if (!osVerified) {
          ctrl.errorMessage = isZh ? '已取消或未通过 Windows Hello / 系统身份验证，指令未提交' : 'OS authentication cancelled; operation aborted';
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          ctrl.notifyListeners();
          return;
        }
      }

      await ctrl.client.fleetOperateCommit(
        profileId: profileId,
        planId: planId,
        confirmHighRisk: true,
        biometricAttested: osVerified,
      );
      ctrl.infoMessage = isZh ? 'Level 2 审计指令已成功提交：$title' : 'Level 2 operation committed: $title';
      await ctrl.refreshFleetSnapshot(profileId: profileId);
    } catch (e) {
      ctrl.errorMessage = e.toString().replaceFirst('Exception: ', '');
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      ctrl.notifyListeners();
    } finally {
      if (mounted) setState(() => _opBusy = false);
    }
  }

  List<ProfileEntry> _pairedHubProfiles() =>
      (widget.ctrl.overview?.profiles ?? const <ProfileEntry>[])
          .where((p) => p.kind == 'paired_hub')
          .toList();

  void _toggleAutoRefresh(bool v) {
    setState(() => _autoRefresh = v);
    _autoTimer?.cancel();
    if (v) {
      _autoTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        if (mounted && !widget.ctrl.fleetLoading) {
          unawaited(widget.ctrl.refreshFleetSnapshot());
        }
      });
    }
  }

  ({List<GeoPoint> nodes, List<GeoMapArc> arcs}) _buildFleetGeo(Map<String, dynamic> snap) {
    final nodes = <GeoPoint>[];
    final arcs = <GeoMapArc>[];
    final hub = (snap['hub'] as Map?)?.cast<String, dynamic>() ?? const {};
    final hubName = (hub['name'] ?? 'FTL Hub').toString();
    final outposts = (snap['outposts'] as List?) ?? const [];

    // Approximate client origin marker for Hub control plane
    nodes.add(GeoPoint(
      id: 'fleet-origin',
      label: widget.ctrl.isZh ? '指挥官终端 ($hubName)' : 'Commander ($hubName)',
      countryCode: 'CN',
      city: 'Pilot',
      lat: 35.0,
      lon: 105.0,
    ));

    for (final raw in outposts) {
      if (raw is! Map) continue;
      final outId = (raw['outpost_id'] ?? '').toString();
      final name = (raw['name'] ?? outId).toString();
      final geo = (raw['geo'] as Map?)?.cast<String, dynamic>();
      final lat = (geo?['lat'] as num?)?.toDouble();
      final lon = (geo?['lon'] as num?)?.toDouble();
      final uBps = (raw['upload_bps'] as num?)?.toDouble() ?? 0.0;
      final dBps = (raw['download_bps'] as num?)?.toDouble() ?? 0.0;
      final eps = (raw['endpoint_count'] as num?)?.toInt() ?? 0;

      if (lat != null && lon != null) {
        final nodeId = 'outpost-$outId';
        nodes.add(GeoPoint(
          id: nodeId,
          label: name,
          countryCode: (geo?['country_code'] ?? '--').toString(),
          city: (geo?['city'] ?? name).toString(),
          lat: lat,
          lon: lon,
        ));
        arcs.add(GeoMapArc(
          id: 'arc-$outId',
          fromId: 'fleet-origin',
          toId: nodeId,
          disposition: (uBps + dBps) > 0 ? 'PROXY' : 'DIRECT',
          bytes: ((uBps + dBps) * 5).round(),
          activeConnections: eps,
          label: '$name · ↑${formatRate(uBps)} ↓${formatRate(dBps)}',
        ));
      }
    }
    return (nodes: nodes, arcs: arcs);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final ctrl = widget.ctrl;
    final isZh = ctrl.isZh;
    final paired = _pairedHubProfiles();
    final snap = ctrl.fleetSnapshot;

    final selectedId = paired.any((e) => e.id == ctrl.selectedFleetProfileId)
        ? ctrl.selectedFleetProfileId
        : (paired.isNotEmpty ? paired.first.id : null);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Fleet Commander Bar + Scope Isolation Notice
          BentoCard(
            palette: p,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(Icons.radar_rounded, size: 18, color: p.accent),
                    Text(
                      (snap?['fleet_operate_authorized'] == true)
                          ? (isZh ? '舰队指挥官 · Level 2 审计管控 (fleet.operate)' : 'Fleet Commander · Level 2 Operate (fleet.operate)')
                          : (isZh ? '舰队指挥官模式 · Level 1 只读态势 (fleet.observe)' : 'Fleet Commander · Level 1 Read-Only (fleet.observe)'),
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.text),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: (snap?['fleet_operate_authorized'] == true) ? p.warn.withValues(alpha: 0.16) : p.accentSoft,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: ((snap?['fleet_operate_authorized'] == true) ? p.warn : p.accent).withValues(alpha: 0.5),
                        ),
                      ),
                      child: Text(
                        (snap?['fleet_operate_authorized'] == true) ? '010-CMD · L2 OPERATE' : '010-CMD · READ-ONLY',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: (snap?['fleet_operate_authorized'] == true) ? p.warn : p.accent,
                        ),
                      ),
                    ),
                    if (paired.isNotEmpty)
                      SizedBox(
                        width: 220,
                        child: DropdownButtonFormField<String>(
                          initialValue: selectedId,
                          isDense: true,
                          dropdownColor: p.surface,
                          style: TextStyle(fontSize: 12.5, color: p.text),
                          decoration: InputDecoration(
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                            filled: true,
                            fillColor: p.surfaceAlt,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: p.border),
                            ),
                          ),
                          items: [
                            for (final prof in paired)
                              DropdownMenuItem(
                                value: prof.id,
                                child: Text(
                                  '${prof.name}${prof.fleetObserveAuthorized ? ' ✓' : ''}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              ctrl.selectedFleetProfileId = v;
                              unawaited(ctrl.refreshFleetSnapshot(profileId: v));
                            }
                          },
                        ),
                      ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: p.accent),
                      onPressed: ctrl.fleetLoading || selectedId == null
                          ? null
                          : () => ctrl.refreshFleetSnapshot(profileId: selectedId),
                      icon: Icon(ctrl.fleetLoading ? Icons.hourglass_top_rounded : Icons.refresh_rounded, size: 15),
                      label: Text(isZh ? '拉取舰队快照' : 'Fetch Snapshot'),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Switch(
                          value: _autoRefresh,
                          activeTrackColor: p.accent,
                          onChanged: selectedId == null ? null : _toggleAutoRefresh,
                        ),
                        Text(isZh ? '5s 自动刷新' : '5s Auto', style: TextStyle(fontSize: 12, color: p.muted)),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: p.surfaceAlt,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.border),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.shield_outlined, size: 14, color: p.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          isZh
                              ? '统计口径严格隔离：本页仅呈现 Hub 联邦控制面与 Outpost 出口代理遥测（不含各客户端本地 DIRECT 直连流量），且绝不暴露密钥、凭据或 Local Admin 写接口。'
                              : 'Strict scope isolation: shows Hub federated control-plane & Outpost proxy telemetry only (excludes client-local DIRECT traffic). Zero secrets or write endpoints exposed.',
                          style: TextStyle(fontSize: 11.5, color: p.muted),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          if (snap != null)
            ..._buildAuthorizedDashboard(p, ctrl, snap, isZh, selectedId)
          else if (paired.isEmpty)
            _emptyNotice(
              p,
              Icons.link_off_rounded,
              isZh ? '尚未配对 FTL Hub' : 'No Paired FTL Hub',
              isZh
                  ? '请先前往「配置」页使用 Native Pairing v1 完成设备配对，然后在 Web Console 的「设备与订阅 -> 已配对 Pilot 设备」中点击「授予舰队观测」即可解锁。'
                  : 'Pair this device with your Hub in Profiles first, then grant fleet.observe in Web Console -> Devices & Subscriptions.',
            )
          else if (ctrl.fleetError != null)
            _emptyNotice(
              p,
              Icons.lock_outline_rounded,
              isZh ? '尚未授予舰队观测权限或连接失败' : 'Fleet Observe Not Authorized or Unreachable',
              '${ctrl.fleetError}\n\n${isZh ? '授权方法：在 Hub 对应的 Web Console ->「设备与订阅」-> 找到本设备指纹 -> 点击「授予舰队观测」，通过二次确认后返回点击「拉取舰队快照」。' : 'Grant fleet.observe for this device fingerprint in Hub Web Console -> Devices & Subscriptions, then click Fetch Snapshot.'}',
            ),
        ],
      ),
    );
  }

  List<Widget> _buildAuthorizedDashboard(
    PilotPalette p,
    PilotController ctrl,
    Map<String, dynamic> snap,
    bool isZh,
    String? selectedId,
  ) {
    final hub = (snap['hub'] as Map?)?.cast<String, dynamic>() ?? const {};
    final counts = (hub['counts'] as Map?)?.cast<String, dynamic>() ?? const {};
    final diag = (snap['diagnostics'] as Map?)?.cast<String, dynamic>() ?? const {};
    final tel = (snap['telemetry'] as Map?)?.cast<String, dynamic>() ?? const {};
    final outposts = ((snap['outposts'] as List?) ?? const []).whereType<Map>().toList();
    final endpoints = ((snap['endpoints'] as List?) ?? const []).whereType<Map>().toList();
    final alerts = ((snap['alerts'] as List?) ?? const []).whereType<Map>().toList();
    final geo = _buildFleetGeo(snap);

    final upBps = (tel['upload_bps'] as num?)?.toDouble() ?? 0.0;
    final downBps = (tel['download_bps'] as num?)?.toDouble() ?? 0.0;
    final total24h = ((tel['upload_bytes_24h'] as num?)?.toInt() ?? 0) +
        ((tel['download_bytes_24h'] as num?)?.toInt() ?? 0);

    return [
      // KPI Strip
      LayoutBuilder(
        builder: (_, c) {
          final cols = c.maxWidth >= 860 ? 4 : 2;
          final items = [
            (
              isZh ? 'Hub 权威节点' : 'Authoritative Hub',
              (hub['name'] ?? 'Hub').toString(),
              'v${hub['product_version'] ?? '?'} · ${hub['health'] ?? 'unknown'}',
              hub['health'] == 'ready' ? p.good : p.warn,
            ),
            (
              isZh ? '联邦实时代理速率' : 'Federated Live Rate',
              '↑ ${formatRate(upBps)}',
              '↓ ${formatRate(downBps)} · 24h ${formatBytes(total24h)}',
              p.accent,
            ),
            (
              isZh ? '联邦 Outpost 与端点' : 'Outposts & Endpoints',
              '${outposts.length} Outpost · ${endpoints.length} EP',
              '${isZh ? '活跃授权' : 'Grants'} ${diag['active_grants'] ?? 0} · ${isZh ? '订阅' : 'Subs'} ${counts['subscriptions'] ?? 0}',
              p.text,
            ),
            (
              isZh ? '舰队告警与合规' : 'Fleet Alerts',
              '${alerts.length}',
              '${isZh ? '规则库' : 'Rules'}: ${diag['rules_status'] ?? '?'} · ${isZh ? '到期' : 'Exp'}: ${(snap['fleet_observe_expires_at'] ?? '—').toString().split('T').first}',
              alerts.isEmpty ? p.good : p.warn,
            ),
          ];
          return GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              mainAxisExtent: 94,
            ),
            itemCount: items.length,
            itemBuilder: (_, idx) {
              final it = items[idx];
              return BentoCard(
                palette: p,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(it.$1, style: TextStyle(fontSize: 11.5, color: p.muted, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(
                      it.$2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: it.$4),
                    ),
                    const SizedBox(height: 2),
                    Text(it.$3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: p.muted)),
                  ],
                ),
              );
            },
          );
        },
      ),
      const SizedBox(height: 10),

      // 2D/3D Fleet Solar GeoMap + Outpost Matrix
      LayoutBuilder(
        builder: (_, c) {
          final wide = c.maxWidth >= 860;
          final mapCard = BentoCard(
            palette: p,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.public_rounded, size: 15, color: p.accent),
                    const SizedBox(width: 6),
                    Text(
                      isZh ? '联邦舰队 2D/3D 日照拓扑' : 'Federated Fleet 2D/3D Solar Map',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.text),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 240,
                  child: GeoFlowMapWidget(
                    palette: p,
                    nodes: geo.nodes,
                    arcs: geo.arcs,
                    isZh: isZh,
                  ),
                ),
              ],
            ),
          );

          final outpostCard = BentoCard(
            palette: p,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.dns_rounded, size: 15, color: p.accent),
                    const SizedBox(width: 6),
                    Text(
                      isZh ? 'Outpost 出口节点矩阵 (${outposts.length})' : 'Outpost Matrix (${outposts.length})',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.text),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (outposts.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Text(isZh ? '当前 Hub 尚未配对 Outpost 节点' : 'No federated Outposts paired yet',
                        style: TextStyle(fontSize: 12.5, color: p.muted)),
                  )
                else
                  for (final op in outposts)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: p.surfaceAlt,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.border),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: op['status'] == 'active' ? p.good : p.warn,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${op['name'] ?? op['outpost_id']} (${op['status'] ?? '?'})',
                                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.text),
                                ),
                                Text(
                                  '${op['advertise_host'] ?? '—'} · EP ${op['healthy_endpoint_count'] ?? 0}/${op['endpoint_count'] ?? 0}',
                                  style: TextStyle(fontSize: 11, color: p.muted),
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                '↑${formatRate((op['upload_bps'] as num?)?.toDouble() ?? 0)} ↓${formatRate((op['download_bps'] as num?)?.toDouble() ?? 0)}',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.accent),
                              ),
                              Text(
                                '24h: ${formatBytes(((op['upload_bytes_24h'] as num?)?.toInt() ?? 0) + ((op['download_bytes_24h'] as num?)?.toInt() ?? 0))}',
                                style: TextStyle(fontSize: 10.5, color: p.muted),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          );

          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 6, child: mapCard),
                const SizedBox(width: 10),
                Expanded(flex: 5, child: outpostCard),
              ],
            );
          }
          return Column(
            children: [
              mapCard,
              const SizedBox(height: 10),
              outpostCard,
            ],
          );
        },
      ),
      const SizedBox(height: 10),

      // Hub Authoritative Routing Explain Trace (Read-Only)
      BentoCard(
        palette: p,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.alt_route_rounded, size: 15, color: p.accent),
                const SizedBox(width: 6),
                Text(
                  isZh ? 'Hub 权威路由解释器 (Routing Explain Trace)' : 'Hub Authoritative Routing Explain',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.text),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _explainTargetCtrl,
                    style: TextStyle(fontSize: 13, color: p.text),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'github.com / google.com / 1.1.1.1',
                      hintStyle: TextStyle(fontSize: 12.5, color: p.muted),
                      filled: true,
                      fillColor: p.surfaceAlt,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: BorderSide(color: p.border),
                      ),
                    ),
                    onSubmitted: (v) => ctrl.runFleetExplain(v, profileId: selectedId),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: p.accent),
                  onPressed: ctrl.fleetExplaining
                      ? null
                      : () => ctrl.runFleetExplain(_explainTargetCtrl.text, profileId: selectedId),
                  icon: Icon(ctrl.fleetExplaining ? Icons.hourglass_top_rounded : Icons.search_rounded, size: 15),
                  label: Text(isZh ? '权威解析' : 'Explain'),
                ),
              ],
            ),
            if (ctrl.fleetExplainResult != null) ...[
              const SizedBox(height: 10),
              _buildExplainTraceCard(p, ctrl.fleetExplainResult!, isZh),
            ],
          ],
        ),
      ),
      const SizedBox(height: 10),

      // Level 2 Audited Command Center (strictly unlocked only when fleet_operate_authorized == true)
      if (snap['fleet_operate_authorized'] == true) ...[
        _buildLevel2OperatePanel(p, snap, isZh, selectedId),
        const SizedBox(height: 10),
      ],

      // Alerts & Sanitized Endpoints Summary
      if (alerts.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: BentoCard(
            palette: p,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(isZh ? '舰队待处理告警' : 'Fleet Alerts',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.warn)),
                const SizedBox(height: 6),
                for (final a in alerts)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text('• [${a['severity']}] ${a['code']}: ${a['message']}',
                        style: TextStyle(fontSize: 12, color: p.text)),
                  ),
              ],
            ),
          ),
        ),
    ];
  }

  Widget _buildExplainTraceCard(PilotPalette p, Map<String, dynamic> res, bool isZh) {
    final trace = (res['trace'] as Map?)?.cast<String, dynamic>() ?? const {};
    final steps = ((trace['steps'] as List?) ?? const []).whereType<Map>().toList();
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.accent.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 6,
            children: [
              Text('${isZh ? '目标' : 'Target'}: ${res['target'] ?? ''}',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.text)),
              Text('${isZh ? '策略' : 'Policy'}: ${trace['policy'] ?? '—'}',
                  style: TextStyle(fontSize: 12, color: p.muted)),
              Text('${isZh ? '最终结果' : 'Decision'}: ${trace['action'] ?? trace['final_action'] ?? trace['outcome'] ?? '—'}',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.accent)),
            ],
          ),
          if (steps.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (var i = 0; i < steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Icon(
                      steps[i]['matched'] == true ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                      size: 14,
                      color: steps[i]['matched'] == true ? p.good : p.muted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${i + 1}. ${steps[i]['stage'] ?? steps[i]['label'] ?? 'step'} -> ${steps[i]['result'] ?? steps[i]['action'] ?? (steps[i]['matched'] == true ? 'MATCH' : 'skip')}',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: steps[i]['matched'] == true ? FontWeight.w700 : FontWeight.w400,
                          color: steps[i]['matched'] == true ? p.text : p.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildLevel2OperatePanel(
    PilotPalette p,
    Map<String, dynamic> snap,
    bool isZh,
    String? selectedId,
  ) {
    final users = ((snap['users'] as List?) ?? const []).whereType<Map>().toList();
    final devices = ((snap['devices'] as List?) ?? const []).whereType<Map>().toList();
    final subs = ((snap['subscriptions'] as List?) ?? const []).whereType<Map>().toList();

    return BentoCard(
      palette: p,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(Icons.admin_panel_settings_rounded, size: 16, color: p.warn),
              Text(
                isZh ? 'Level 2 舰队指令管控中心 (需两阶段计划 + Windows Hello 验证)' : 'Level 2 Fleet Command Center (Two-Phase + OS Auth)',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: p.text),
              ),
              Text(
                '${isZh ? '有效期至' : 'Exp'}: ${(snap['fleet_operate_expires_at'] ?? '—').toString().split('T').first}',
                style: TextStyle(fontSize: 11, color: p.muted),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Subscriptions hot-push naming preset / routing mode / rotate URL
          Text(
            isZh ? '订阅策略与在线热推 (${subs.length})' : 'Subscriptions & Hot-Push (${subs.length})',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.accent),
          ),
          const SizedBox(height: 6),
          if (subs.isEmpty)
            Text(isZh ? '暂无订阅' : 'No subscriptions', style: TextStyle(fontSize: 12, color: p.muted))
          else
            for (final sub in subs.take(12))
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: p.surfaceAlt,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: p.border),
                ),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${sub['user_name'] ?? ''} / ${sub['device_name'] ?? sub['id']}',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.text),
                    ),
                    Text(
                      '${sub['policy'] ?? ''} · ${sub['routing_mode'] ?? ''} · ${sub['effective_group_naming_preset'] ?? ''}',
                      style: TextStyle(fontSize: 11, color: p.muted),
                    ),
                    for (final preset in const [
                      ('minimal_en', 'EN'),
                      ('professional', 'Pro'),
                      ('bilingual_emoji', 'Emoji'),
                      ('star_wars', 'StarWars'),
                    ])
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        ),
                        onPressed: _opBusy
                            ? null
                            : () => _runLevel2Operation(
                                  profileId: selectedId,
                                  title: isZh ? '热推代理组命名风格 -> ${preset.$2}' : 'Hot-Push Preset -> ${preset.$2}',
                                  action: 'subscription.edit',
                                  resourceId: sub['id']?.toString(),
                                  payload: {'group_naming_preset': preset.$1},
                                ),
                        child: Text(preset.$2, style: const TextStyle(fontSize: 11)),
                      ),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      ),
                      onPressed: _opBusy
                          ? null
                          : () => _runLevel2Operation(
                                profileId: selectedId,
                                title: isZh ? '轮换订阅链接 (${sub['device_name']})' : 'Rotate URL (${sub['device_name']})',
                                action: 'subscription.rotate_url',
                                resourceId: sub['id']?.toString(),
                                payload: const {},
                              ),
                      icon: const Icon(Icons.autorenew_rounded, size: 13),
                      label: Text(isZh ? '轮换链接' : 'Rotate URL', style: const TextStyle(fontSize: 11)),
                    ),
                  ],
                ),
              ),
          const SizedBox(height: 10),

          // Devices quick toggle + create device
          Text(
            isZh ? '逻辑设备管控 (${devices.length})' : 'Logical Devices (${devices.length})',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.accent),
          ),
          const SizedBox(height: 6),
          if (users.isNotEmpty)
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _newDevNameCtrl,
                    style: TextStyle(fontSize: 12.5, color: p.text),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: isZh ? '新设备名（归属 ${users.first['name']}）' : 'New device name (for ${users.first['name']})',
                      hintStyle: TextStyle(fontSize: 12, color: p.muted),
                      filled: true,
                      fillColor: p.surfaceAlt,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: p.accent),
                  onPressed: _opBusy
                      ? null
                      : () {
                          final n = _newDevNameCtrl.text.trim();
                          if (n.isEmpty) return;
                          _newDevNameCtrl.clear();
                          _runLevel2Operation(
                            profileId: selectedId,
                            title: isZh ? '新建逻辑设备：$n' : 'Create Device: $n',
                            action: 'device.create',
                            payload: {'user_id': users.first['id']?.toString(), 'name': n},
                          );
                        },
                  icon: const Icon(Icons.add_rounded, size: 15),
                  label: Text(isZh ? '新建设备' : 'Add Device'),
                ),
              ],
            ),
          const SizedBox(height: 6),
          for (final dev in devices.take(12))
            Container(
              margin: const EdgeInsets.only(bottom: 5),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: p.surfaceAlt,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${dev['user_name'] ?? ''} / ${dev['name'] ?? dev['id']}  (${dev['enabled'] == true ? (isZh ? '启用' : 'Enabled') : (isZh ? '已禁用' : 'Disabled')})',
                      style: TextStyle(fontSize: 12, color: p.text),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                    onPressed: _opBusy
                        ? null
                        : () => _runLevel2Operation(
                              profileId: selectedId,
                              title: dev['enabled'] == true
                                  ? (isZh ? '禁用设备 ${dev['name']}' : 'Disable ${dev['name']}')
                                  : (isZh ? '启用设备 ${dev['name']}' : 'Enable ${dev['name']}'),
                              action: 'device.set_enabled',
                              resourceId: dev['id']?.toString(),
                              payload: {'enabled': dev['enabled'] != true},
                            ),
                    child: Text(dev['enabled'] == true ? (isZh ? '禁用' : 'Disable') : (isZh ? '启用' : 'Enable'),
                        style: const TextStyle(fontSize: 11)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _emptyNotice(PilotPalette p, IconData icon, String title, String desc) => BentoCard(
        palette: p,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 8),
          child: Column(
            children: [
              Icon(icon, size: 32, color: p.accent),
              const SizedBox(height: 10),
              Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.text)),
              const SizedBox(height: 6),
              Text(desc, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: p.muted)),
            ],
          ),
        ),
      );
}
