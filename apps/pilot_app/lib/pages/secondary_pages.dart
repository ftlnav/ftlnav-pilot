import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../android_vpn_bridge.dart';
import '../models.dart';
import '../pilot_controller.dart';
import '../widgets/sparkline_card.dart';

const _winChannel = MethodChannel('ftlnav.pilot/window');

class RequestsPage extends StatefulWidget {
  final PilotPalette palette;
  final PilotController ctrl;

  const RequestsPage({super.key, required this.palette, required this.ctrl});

  @override
  State<RequestsPage> createState() => _RequestsPageState();
}

class _RequestsPageState extends State<RequestsPage> {
  String _filter = 'ALL';
  String _search = '';

  String _cleanHost(String raw) {
    final h = raw.trim().toLowerCase();
    final colon = h.indexOf(':');
    return colon > 0 ? h.substring(0, colon) : h;
  }

  Future<void> _openExplainOverrideDialog(BuildContext context, ConnectionRecord r) async {
    final p = widget.palette;
    final ctrl = widget.ctrl;
    final isZh = ctrl.isZh;
    final host = _cleanHost(r.host);
    Map<String, dynamic>? explain;
    if (ctrl.client.isStarted && host.isNotEmpty) {
      explain = await ctrl.client.explainLocalRule(host).catchError((_) => <String, dynamic>{});
    }
    if (!context.mounted) return;

    Future<void> applyOverride(String action) async {
      final isIp = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host);
      final rule = isIp ? 'IP-CIDR,$host/32,$action' : 'DOMAIN-SUFFIX,$host,$action';
      Navigator.of(context).pop();
      await ctrl.runAction(
        () => ctrl.client.addRuleOverride(rule),
        okNote: isZh ? '已写入置顶覆写规则并热重载：$rule' : 'Override applied & reloaded: $rule',
      );
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Row(
          children: [
            Icon(Icons.alt_route_rounded, size: 18, color: p.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                isZh ? '路由解释与一键覆写' : 'Rule Explain & 1-Click Override',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.text),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _kvLine(p, isZh ? '目标主机' : 'Target Host', ctrl.maskText(host, kind: 'host')),
              _kvLine(p, isZh ? '进程 / 协议' : 'Process / Net', '${r.processName.isEmpty ? 'loopback' : r.processName} · ${r.network}'),
              _kvLine(p, isZh ? '当前出口' : 'Current Exit', '${r.exitNode} (${r.disposition})'),
              if (r.rule.isNotEmpty) _kvLine(p, isZh ? '连接命中规则' : 'Active Rule', r.rule),
              if (explain != null && explain.isNotEmpty) ...[
                const Divider(height: 18),
                Text(isZh ? '本地规则引擎即时解释' : 'Local Rule Engine Explain',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.accent)),
                const SizedBox(height: 6),
                _kvLine(p, isZh ? '匹配规则' : 'Matched Rule', '${explain['matched_rule'] ?? '—'}'),
                _kvLine(p, isZh ? '策略目标' : 'Target Group', '${explain['target_group'] ?? '—'}'),
                _kvLine(p, isZh ? '规则来源' : 'Source', '${explain['source'] ?? '—'} (${explain['evaluated_rules'] ?? 0} checked)'),
              ],
              const Divider(height: 20),
              Text(
                isZh
                    ? '一键为该域名添加最高优先级置顶覆写规则（立即写入配置并热重载 Mihomo）：'
                    : 'Prepend a top-priority override rule and hot-reload Mihomo immediately:',
                style: TextStyle(fontSize: 12, color: p.muted),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: p.good),
                    onPressed: host.isEmpty ? null : () => applyOverride('PROXY'),
                    icon: const Icon(Icons.public_rounded, size: 15),
                    label: Text(isZh ? '强制代理 (PROXY)' : 'Force PROXY'),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: p.accent),
                    onPressed: host.isEmpty ? null : () => applyOverride('DIRECT'),
                    icon: const Icon(Icons.near_me_rounded, size: 15),
                    label: Text(isZh ? '强制直连 (DIRECT)' : 'Force DIRECT'),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: p.danger),
                    onPressed: host.isEmpty ? null : () => applyOverride('REJECT'),
                    icon: const Icon(Icons.block_rounded, size: 15),
                    label: Text(isZh ? '强制拒绝 (REJECT)' : 'Force REJECT'),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(isZh ? '关闭' : 'Close')),
        ],
      ),
    );
  }

  Widget _kvLine(PilotPalette p, String k, String v) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          children: [
            SizedBox(width: 96, child: Text(k, style: TextStyle(fontSize: 12, color: p.muted))),
            Expanded(
              child: Text(
                v,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.text, fontFamily: 'Consolas'),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final ctrl = widget.ctrl;
    final isZh = ctrl.isZh;
    final all = ctrl.overview?.telemetry.connections ?? const <ConnectionRecord>[];
    final q = _search.trim().toLowerCase();
    final rows = all.where((c) {
      if (_filter != 'ALL' && c.disposition != _filter) return false;
      if (q.isEmpty) return true;
      return c.host.toLowerCase().contains(q) ||
          c.exitNode.toLowerCase().contains(q) ||
          c.processName.toLowerCase().contains(q) ||
          c.rule.toLowerCase().contains(q);
    }).toList();

    return BentoCard(
      palette: p,
      child: Column(
        children: [
          Row(
            children: [
              for (final f in ['ALL', 'PROXY', 'DIRECT', 'REJECT'])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(f, style: const TextStyle(fontSize: 11.5)),
                    selected: _filter == f,
                    onSelected: (_) => setState(() => _filter = f),
                  ),
                ),
              const SizedBox(width: 8),
              SizedBox(
                width: 240,
                child: TextField(
                  onChanged: (v) => setState(() => _search = v),
                  style: TextStyle(fontSize: 12.5, color: p.text),
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search_rounded, size: 16, color: p.muted),
                    hintText: isZh ? '筛选域名 / 进程 / 节点' : 'Filter host / process / exit',
                    hintStyle: TextStyle(color: p.muted),
                    filled: true,
                    fillColor: p.surfaceAlt,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: p.border)),
                  ),
                ),
              ),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: ctrl.busy ? null : () => ctrl.runAction(() => ctrl.client.closeAllConnections()),
                icon: Icon(Icons.close_rounded, size: 15, color: p.danger),
                label: Text(isZh ? '断开全部' : 'Close All', style: TextStyle(color: p.danger)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: rows.isEmpty
                ? Center(child: Text(isZh ? '暂无匹配连接记录' : 'No matching connections', style: TextStyle(color: p.muted)))
                : ListView.builder(
                    itemCount: rows.length,
                    itemExtent: 36,
                    itemBuilder: (_, idx) {
                      final r = rows[idx];
                      final color = r.disposition == 'PROXY'
                          ? p.good
                          : r.disposition == 'REJECT'
                              ? p.danger
                              : p.accent;
                      final displayHost = ctrl.maskText(
                        r.destinationPort.isNotEmpty ? '${r.host}:${r.destinationPort}' : r.host,
                        kind: 'host',
                      );
                      return Container(
                        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.border.withValues(alpha: 0.35)))),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 120,
                              child: Text(
                                r.processName.isEmpty ? 'loopback' : r.processName,
                                style: TextStyle(fontSize: 12, color: p.muted),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Expanded(
                              flex: 3,
                              child: InkWell(
                                onTap: () => _openExplainOverrideDialog(context, r),
                                child: Text(
                                  displayHost,
                                  style: TextStyle(fontSize: 12.5, color: p.text),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            SizedBox(width: 64, child: Text(r.network, style: TextStyle(fontSize: 11.5, color: p.muted))),
                            SizedBox(
                              width: 128,
                              child: Text(
                                r.exitNode,
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            SizedBox(width: 76, child: Text('↓ ${formatBytes(r.downloadBytes)}', textAlign: TextAlign.right, style: TextStyle(fontSize: 11.5, color: p.muted))),
                            SizedBox(width: 76, child: Text('↑ ${formatBytes(r.uploadBytes)}', textAlign: TextAlign.right, style: TextStyle(fontSize: 11.5, color: p.muted))),
                            Tooltip(
                              message: isZh ? '规则解释与一键覆写' : 'Explain & Override',
                              child: IconButton(
                                icon: Icon(Icons.alt_route_rounded, size: 15, color: p.accent),
                                onPressed: () => _openExplainOverrideDialog(context, r),
                              ),
                            ),
                            IconButton(
                              icon: Icon(Icons.close_rounded, size: 14, color: p.muted),
                              onPressed: () => ctrl.runAction(() => ctrl.client.closeConnection(r.id)),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class ToolsPage extends StatefulWidget {
  final PilotPalette palette;
  final PilotController ctrl;

  const ToolsPage({super.key, required this.palette, required this.ctrl});

  @override
  State<ToolsPage> createState() => _ToolsPageState();
}

class _ToolsPageState extends State<ToolsPage> {
  int _tab = 0; // 0 = logs, 1 = 30d traffic ledger, 2 = overrides + leak check + updater
  final _explainTargetCtrl = TextEditingController(text: 'github.com');
  final _newRuleCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.ctrl.client.isStarted && widget.ctrl.ledgerSummary == null) {
      widget.ctrl.refreshLedger();
    }
  }

  @override
  void dispose() {
    _explainTargetCtrl.dispose();
    _newRuleCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final ctrl = widget.ctrl;
    final isZh = ctrl.isZh;

    return BentoCard(
      palette: p,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ChoiceChip(
                avatar: Icon(Icons.terminal_rounded, size: 15, color: _tab == 0 ? p.accent : p.muted),
                label: Text(isZh ? '运行日志与诊断' : 'Logs & Diagnostics'),
                selected: _tab == 0,
                onSelected: (_) => setState(() => _tab = 0),
              ),
              ChoiceChip(
                avatar: Icon(Icons.bar_chart_rounded, size: 15, color: _tab == 1 ? p.accent : p.muted),
                label: Text(isZh ? '30 天流量账本' : '30d Traffic Ledger'),
                selected: _tab == 1,
                onSelected: (_) {
                  setState(() => _tab = 1);
                  ctrl.refreshLedger();
                },
              ),
              ChoiceChip(
                avatar: Icon(Icons.shield_outlined, size: 15, color: _tab == 2 ? p.accent : p.muted),
                label: Text(isZh ? '规则覆写 · 泄漏体检 · 更新' : 'Overrides · Leak Check · Updates'),
                selected: _tab == 2,
                onSelected: (_) => setState(() => _tab = 2),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _tab == 0
                ? _buildLogsTab(p, ctrl, isZh)
                : _tab == 1
                    ? _buildLedgerTab(p, ctrl, isZh)
                    : _buildSecurityAndOverridesTab(p, ctrl, isZh),
          ),
        ],
      ),
    );
  }

  Widget _buildLogsTab(PilotPalette p, PilotController ctrl, bool isZh) {
    final ov = ctrl.overview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.terminal_rounded, size: 16, color: p.accent),
            const SizedBox(width: 8),
            Text(isZh ? '运行日志与环境诊断' : 'Runtime Logs & Diagnostics',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.text)),
            const Spacer(),
            OutlinedButton.icon(
              onPressed: ctrl.probingExit ? null : () => ctrl.refreshExitIp(),
              icon: const Icon(Icons.public_rounded, size: 14),
              label: Text(isZh ? '探测出口 IP' : 'Probe Exit IP'),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: ctrl.probingServices ? null : () => ctrl.refreshProbes(),
              icon: const Icon(Icons.bolt_rounded, size: 14),
              label: Text(isZh ? '全量探测服务' : 'Probe Services'),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: () => ctrl.runAction(() => ctrl.client.clearLogs()),
              child: Text(isZh ? '清空日志' : 'Clear'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            _diagChip(p, 'UI Engine', 'Flutter GPU Native'),
            _diagChip(p, 'Core Runtime', 'Rust FFI (${ctrl.client.ffiVersion ?? '0.3.0-beta.1'}) · ${ov?.engine.version ?? 'mihomo'}'),
            _diagChip(p, 'Win32 JobGuard', (ov?.engine.jobObjectActive ?? false) ? 'Active' : 'Standby'),
            _diagChip(p, 'Storage', ov?.storageBackend ?? 'Windows DPAPI'),
            _diagChip(p, 'Wintun', (ov?.wintunPresent ?? false) ? 'Ready' : 'Missing'),
            _diagChip(p, 'GeoIP MMDB', (ov?.geoipMmdbLoaded ?? false) ? 'Loaded' : 'Prefix Fallback'),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: p.canvas,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.border),
            ),
            child: ListView.builder(
              itemCount: ctrl.logs.length,
              itemExtent: 22,
              itemBuilder: (_, idx) {
                final l = ctrl.logs[idx];
                final t = DateTime.fromMillisecondsSinceEpoch(l.ts * 1000).toLocal().toString().substring(11, 19);
                return Row(
                  children: [
                    SizedBox(width: 68, child: Text(t, style: TextStyle(fontSize: 11.5, color: p.muted, fontFamily: 'Consolas'))),
                    SizedBox(
                      width: 52,
                      child: Text(
                        l.level.toUpperCase(),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: l.level == 'error' ? p.danger : p.accent,
                          fontFamily: 'Consolas',
                        ),
                      ),
                    ),
                    SizedBox(width: 82, child: Text(l.component, style: TextStyle(fontSize: 11.5, color: p.muted, fontFamily: 'Consolas'), overflow: TextOverflow.ellipsis)),
                    Expanded(child: Text(l.message, style: TextStyle(fontSize: 11.5, color: p.text, fontFamily: 'Consolas'), overflow: TextOverflow.ellipsis)),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLedgerTab(PilotPalette p, PilotController ctrl, bool isZh) {
    final l = ctrl.ledgerSummary;
    final up = (l?['total_upload_bytes'] as num?)?.toInt() ?? 0;
    final down = (l?['total_download_bytes'] as num?)?.toInt() ?? 0;
    final proxyB = (l?['proxy_bytes'] as num?)?.toInt() ?? 0;
    final directB = (l?['direct_bytes'] as num?)?.toInt() ?? 0;
    final topProc = (l?['top_processes'] as List?) ?? const [];
    final topNodes = (l?['top_nodes'] as List?) ?? const [];
    final topHosts = (l?['top_hosts'] as List?) ?? const [];

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final w in [
                ('today', isZh ? '今日 (24h)' : 'Today'),
                ('7d', isZh ? '近 7 天' : '7 Days'),
                ('30d', isZh ? '近 30 天' : '30 Days'),
              ])
                ChoiceChip(
                  label: Text(w.$2, style: const TextStyle(fontSize: 12)),
                  selected: ctrl.ledgerWindow == w.$1,
                  onSelected: (_) => ctrl.refreshLedger(window: w.$1),
                ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => ctrl.refreshLedger(),
                icon: const Icon(Icons.refresh_rounded, size: 15),
                label: Text(isZh ? '刷新账本' : 'Refresh'),
              ),
              OutlinedButton.icon(
                onPressed: ctrl.busy
                    ? null
                    : () => ctrl.runAction(() async {
                          await ctrl.client.clearLedger();
                          await ctrl.refreshLedger();
                        }, okNote: isZh ? '本地流量账本已清空' : 'Traffic ledger cleared'),
                icon: Icon(Icons.delete_outline_rounded, size: 15, color: p.danger),
                label: Text(isZh ? '清空记录' : 'Clear Ledger', style: TextStyle(color: p.danger)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _kpiBox(p, isZh ? '累计下载' : 'Total Download', formatBytes(down), p.accent),
              _kpiBox(p, isZh ? '累计上传' : 'Total Upload', formatBytes(up), p.text),
              _kpiBox(p, isZh ? '代理通道 (PROXY)' : 'Proxy Traffic', formatBytes(proxyB), p.good),
              _kpiBox(p, isZh ? '直连通道 (DIRECT)' : 'Direct Traffic', formatBytes(directB), p.warn),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (_, c) {
              final narrow = c.maxWidth < 760;
              final panels = [
                _ledgerTable(p, isZh ? 'Top 应用进程' : 'Top Processes', topProc, maskHost: false),
                _ledgerTable(p, isZh ? 'Top 出口节点' : 'Top Exit Nodes', topNodes, maskHost: false),
                _ledgerTable(p, isZh ? 'Top 访问域名' : 'Top Domains', topHosts, maskHost: true),
              ];
              if (narrow) {
                return Column(
                  children: [
                    for (final w in panels) Padding(padding: const EdgeInsets.only(bottom: 12), child: w),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: panels[0]),
                  const SizedBox(width: 12),
                  Expanded(child: panels[1]),
                  const SizedBox(width: 12),
                  Expanded(child: panels[2]),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _kpiBox(PilotPalette p, String label, String value, Color accent) => Container(
        width: 185,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: p.surfaceAlt,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: p.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 11.5, color: p.muted)),
            const SizedBox(height: 6),
            Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: accent)),
          ],
        ),
      );

  Widget _ledgerTable(PilotPalette p, String title, List<dynamic> items, {required bool maskHost}) {
    final ctrl = widget.ctrl;
    final isZh = ctrl.isZh;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: p.text)),
          const SizedBox(height: 8),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(isZh ? '当前周期暂无记录' : 'No data in window', style: TextStyle(fontSize: 12, color: p.muted)),
            )
          else
            for (final raw in items.take(10))
              Builder(builder: (_) {
                final m = Map<String, dynamic>.from(raw as Map);
                final name = '${m['name'] ?? '—'}';
                final total = (m['total_bytes'] as num?)?.toInt() ?? 0;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          maskHost ? ctrl.maskText(name, kind: 'host') : name,
                          style: TextStyle(fontSize: 12, color: p.text, fontFamily: 'Consolas'),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(formatBytes(total), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.accent)),
                    ],
                  ),
                );
              }),
        ],
      ),
    );
  }

  Widget _buildSecurityAndOverridesTab(PilotPalette p, PilotController ctrl, bool isZh) {
    final overrides = ctrl.overview?.settings.customRuleOverrides ?? const <String>[];
    final explain = ctrl.localRuleExplain;
    final leak = ctrl.leakReport;
    final upd = ctrl.updateCheck;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Local Rule Explain & Custom Overrides
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: p.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(isZh ? '本地规则解释与置顶覆写 (009-I)' : 'Local Rule Explain & Top-Priority Overrides (009-I)',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.text)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _explainTargetCtrl,
                        style: TextStyle(fontSize: 12.5, color: p.text),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: isZh ? '输入域名或 IP 进行本地规则命中测试...' : 'Enter domain or IP to test local rule match...',
                          filled: true,
                          fillColor: p.canvas,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: p.accent),
                      onPressed: () => ctrl.explainLocalTarget(_explainTargetCtrl.text),
                      icon: const Icon(Icons.alt_route_rounded, size: 15),
                      label: Text(isZh ? '本地解释' : 'Explain'),
                    ),
                  ],
                ),
                if (explain != null) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: p.canvas,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: p.accent.withValues(alpha: 0.45)),
                    ),
                    child: Wrap(
                      spacing: 14,
                      runSpacing: 6,
                      children: [
                        Text('${isZh ? '目标' : 'Target'}: ${explain['target']}', style: TextStyle(fontSize: 12, color: p.text, fontFamily: 'Consolas')),
                        Text('${isZh ? '命中' : 'Rule'}: ${explain['matched_rule']}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.accent, fontFamily: 'Consolas')),
                        Text('${isZh ? '动作/组' : 'Group'}: ${explain['target_group']}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.good)),
                        Text('${isZh ? '来源' : 'Source'}: ${explain['source']}', style: TextStyle(fontSize: 11.5, color: p.muted)),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _newRuleCtrl,
                        style: TextStyle(fontSize: 12.5, color: p.text, fontFamily: 'Consolas'),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: 'DOMAIN-SUFFIX,example.com,DIRECT',
                          filled: true,
                          fillColor: p.canvas,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: ctrl.busy
                          ? null
                          : () {
                              final r = _newRuleCtrl.text.trim();
                              if (r.isEmpty) return;
                              _newRuleCtrl.clear();
                              ctrl.runAction(
                                () => ctrl.client.addRuleOverride(r),
                                okNote: isZh ? '已添加覆写规则并热重载' : 'Override added & reloaded',
                              );
                            },
                      icon: const Icon(Icons.add_rounded, size: 15),
                      label: Text(isZh ? '置顶添加' : 'Add Override'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (overrides.isEmpty)
                  Text(isZh ? '暂无自定义置顶覆写规则' : 'No custom rule overrides configured',
                      style: TextStyle(fontSize: 12, color: p.muted))
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final rule in overrides)
                        Chip(
                          backgroundColor: p.canvas,
                          side: BorderSide(color: p.border),
                          label: Text(rule, style: TextStyle(fontSize: 11.5, color: p.text, fontFamily: 'Consolas')),
                          deleteIcon: Icon(Icons.close_rounded, size: 14, color: p.danger),
                          onDeleted: () => ctrl.runAction(
                            () => ctrl.client.removeRuleOverride(rule),
                            okNote: isZh ? '已移除覆写规则' : 'Override removed',
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 2. Leak Self-Check & Built-in Updater side by side
          LayoutBuilder(
            builder: (_, c) {
              final leakCard = _buildLeakCard(p, ctrl, leak, isZh);
              final updateCard = _buildUpdateCard(p, ctrl, upd, isZh);
              if (c.maxWidth < 760) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [leakCard, const SizedBox(height: 12), updateCard],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: leakCard),
                  const SizedBox(width: 12),
                  Expanded(child: updateCard),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildLeakCard(PilotPalette p, PilotController ctrl, Map<String, dynamic>? leak, bool isZh) {
    final checks = (leak?['checks'] as List?) ?? const [];
    final directIp = ctrl.maskText('${leak?['direct_ip'] ?? '—'}', kind: 'ip');
    final proxyIp = ctrl.maskText('${leak?['proxy_ip'] ?? '—'}', kind: 'ip');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.verified_user_outlined, size: 16, color: p.good),
              const SizedBox(width: 6),
              Expanded(
                child: Text(isZh ? 'DNS / IPv6 / 出口泄漏自检' : 'DNS / IPv6 / Exit Leak Self-Check',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.text)),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: p.accent),
                onPressed: ctrl.leakChecking ? null : () => ctrl.runLeakSelfCheck(),
                icon: const Icon(Icons.radar_rounded, size: 15),
                label: Text(ctrl.leakChecking ? (isZh ? '体检中...' : 'Checking...') : (isZh ? '一键体检' : 'Run Check')),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (leak == null)
            Text(
              isZh
                  ? '点击「一键体检」对比直连出口与代理出口 IP，并检查 TUN DNS 劫持、IPv6 及 Kill Switch 安全态势。'
                  : 'Click Run Check to compare Direct vs Proxy exit IP and verify DNS, IPv6, and Kill Switch posture.',
              style: TextStyle(fontSize: 12, color: p.muted),
            )
          else ...[
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                _diagChip(p, isZh ? '直连出口' : 'Direct IP', directIp),
                _diagChip(p, isZh ? '代理出口' : 'Proxy IP', proxyIp),
              ],
            ),
            const SizedBox(height: 8),
            for (final raw in checks)
              Builder(builder: (_) {
                final item = Map<String, dynamic>.from(raw as Map);
                final st = '${item['status'] ?? 'info'}';
                final col = st == 'pass' ? p.good : st == 'warn' ? p.warn : p.accent;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        st == 'pass' ? Icons.check_circle_rounded : st == 'warn' ? Icons.warning_amber_rounded : Icons.info_outline_rounded,
                        size: 15,
                        color: col,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${item['title'] ?? ''}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.text)),
                            Text('${item['detail'] ?? ''}', style: TextStyle(fontSize: 11.5, color: p.muted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ],
      ),
    );
  }

  Widget _buildUpdateCard(PilotPalette p, PilotController ctrl, Map<String, dynamic>? upd, bool isZh) {
    final curVer = ctrl.overview?.version ?? '0.3.0-beta.1';
    final latest = upd?['latest_version'] as String?;
    final hasUpdate = upd?['update_available'] == true;
    final err = upd?['error'] as String?;
    final assetName = upd?['platform_asset_name'] as String?;
    final assetUrl = upd?['platform_asset_url'] as String?;
    final releaseUrl = upd?['release_url'] as String?;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.system_update_alt_rounded, size: 16, color: p.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(isZh ? '版本检查与安装包更新 (009-PKG)' : 'Version Check & Installer Updates (009-PKG)',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.text)),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: p.accent),
                onPressed: ctrl.checkingUpdate ? null : () => ctrl.runUpdateCheck(),
                icon: const Icon(Icons.refresh_rounded, size: 15),
                label: Text(ctrl.checkingUpdate ? (isZh ? '检查中...' : 'Checking...') : (isZh ? '检查更新' : 'Check Updates')),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text('${isZh ? '当前版本' : 'Current Version'}: v$curVer',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.text, fontFamily: 'Consolas')),
          const SizedBox(height: 6),
          if (upd == null)
            Text(
              isZh
                  ? '支持内置 SemVer 版本比对与 SHA-256 校验，更新通道可在「设置」页面自定义。'
                  : 'Built-in SemVer update check & SHA-256 verification. Customize channel URL in Settings.',
              style: TextStyle(fontSize: 12, color: p.muted),
            )
          else if (err != null && err.isNotEmpty)
            Text('${isZh ? '检查失败' : 'Update check failed'}: $err', style: TextStyle(fontSize: 12, color: p.warn))
          else ...[
            Text(
              hasUpdate
                  ? (isZh ? '发现新版本：$latest' : 'Update available: $latest')
                  : (isZh ? '已是最新版本 (${latest ?? curVer})' : 'Up to date (${latest ?? curVer})'),
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: hasUpdate ? p.good : p.accent),
            ),
            if (assetName != null) ...[
              const SizedBox(height: 4),
              Text('${isZh ? '匹配安装包' : 'Matched Asset'}: $assetName', style: TextStyle(fontSize: 11.5, color: p.muted, fontFamily: 'Consolas')),
            ],
            if (assetUrl != null || releaseUrl != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  final u = assetUrl ?? releaseUrl ?? '';
                  Clipboard.setData(ClipboardData(text: u));
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(isZh ? '已复制下载链接到剪贴板' : 'Copied release URL to clipboard')),
                  );
                },
                icon: const Icon(Icons.copy_rounded, size: 14),
                label: Text(isZh ? '复制安装包 / Release 链接' : 'Copy Asset / Release URL'),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _diagChip(PilotPalette p, String k, String v) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: p.canvas,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: p.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$k: ', style: TextStyle(fontSize: 11.5, color: p.muted)),
            Text(v, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.text)),
          ],
        ),
      );
}

class SettingsPage extends StatefulWidget {
  final PilotPalette palette;
  final PilotController ctrl;

  const SettingsPage({super.key, required this.palette, required this.ctrl});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _portCtrl = TextEditingController();
  final _mihomoCtrl = TextEditingController();
  final _mmdbCtrl = TextEditingController();
  final _updateUrlCtrl = TextEditingController();
  String _skin = 'command-deck';
  String _theme = 'dark';
  String _lang = 'zh-CN';
  bool _allowLan = false;
  bool _dnsCapture = false;
  bool _autoStart = false;
  bool _closeToTray = true;
  bool _startMinimized = false;
  bool _tunKillSwitch = false;
  bool _globalHotkeys = true;
  String _perAppMode = 'all';
  List<String> _perAppPackages = [];
  bool _androidIpv6 = false;
  bool _loaded = false;

  void _syncFromOverview() {
    final s = widget.ctrl.overview?.settings;
    if (s == null || _loaded) return;
    _loaded = true;
    _portCtrl.text = '${s.mixedPort}';
    _mihomoCtrl.text = s.mihomoBinaryPath ?? '';
    _mmdbCtrl.text = s.geoipMmdbPath ?? '';
    _updateUrlCtrl.text = s.updateChannelUrl ?? '';
    _skin = s.skin;
    _theme = s.themeMode;
    _lang = s.language;
    _allowLan = s.allowLan;
    _dnsCapture = s.dnsCapture;
    _autoStart = s.autoStart;
    _closeToTray = s.closeToTray;
    _startMinimized = s.startMinimized;
    _tunKillSwitch = s.tunKillSwitch;
    _globalHotkeys = s.globalHotkeysEnabled;
    _perAppMode = s.androidPerAppMode;
    _perAppPackages = List<String>.from(s.androidPerAppPackages);
    _androidIpv6 = s.androidIpv6Enabled;
  }

  Future<void> _openPerAppPickerDialog(BuildContext context, PilotPalette p, bool isZh) async {
    final apps = await AndroidVpnBridge.listInstalledApps();
    if (!context.mounted) return;
    final selected = Set<String>.from(_perAppPackages);
    var query = '';
    var showSystem = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          final filtered = apps.where((a) {
            if (!showSystem && a.isSystem) return false;
            if (query.isEmpty) return true;
            final q = query.toLowerCase();
            return a.label.toLowerCase().contains(q) || a.packageName.toLowerCase().contains(q);
          }).toList();
          return AlertDialog(
            backgroundColor: p.surface,
            title: Text(
              isZh ? '选择应用 (${selected.length} 已选)' : 'Select Apps (${selected.length})',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.text),
            ),
            content: SizedBox(
              width: 440,
              height: 420,
              child: Column(
                children: [
                  TextField(
                    style: TextStyle(fontSize: 13, color: p.text),
                    decoration: InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search_rounded, size: 16, color: p.muted),
                      hintText: isZh ? '按应用名或包名搜索...' : 'Search app or package...',
                      filled: true,
                      fillColor: p.surfaceAlt,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    onChanged: (v) => setDlg(() => query = v.trim()),
                  ),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: showSystem,
                    title: Text(isZh ? '显示系统应用' : 'Show system apps', style: TextStyle(fontSize: 12, color: p.muted)),
                    onChanged: (v) => setDlg(() => showSystem = v ?? false),
                  ),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: Text(
                              isZh ? '未找到匹配应用（仅在 Android 真机/模拟器中可读取列表）' : 'No matching installed apps',
                              style: TextStyle(fontSize: 12, color: p.muted),
                            ),
                          )
                        : ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (_, i) {
                              final app = filtered[i];
                              final checked = selected.contains(app.packageName);
                              return CheckboxListTile(
                                dense: true,
                                value: checked,
                                title: Text(app.label, style: TextStyle(fontSize: 13, color: p.text)),
                                subtitle: Text(app.packageName, style: TextStyle(fontSize: 11, color: p.muted)),
                                onChanged: (v) => setDlg(() {
                                  if (v == true) {
                                    selected.add(app.packageName);
                                  } else {
                                    selected.remove(app.packageName);
                                  }
                                }),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(isZh ? '取消' : 'Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: p.accent),
                onPressed: () {
                  setState(() => _perAppPackages = selected.toList()..sort());
                  Navigator.of(ctx).pop();
                },
                child: Text(isZh ? '确定' : 'Apply'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _portCtrl.dispose();
    _mihomoCtrl.dispose();
    _mmdbCtrl.dispose();
    _updateUrlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _syncFromOverview();
    final p = widget.palette;
    final ctrl = widget.ctrl;
    final s = ctrl.overview?.settings;
    final isZh = ctrl.isZh;

    return SingleChildScrollView(
      child: BentoCard(
        palette: p,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(isZh ? '外观、内核、安全与同步设置' : 'Appearance, Engine, Safety & Sync Settings',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.text)),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _dropdown(
                        p,
                        isZh ? '界面结构皮肤' : 'Structural Skin',
                        _skin,
                        [
                          ('command-deck', isZh ? '航行控制台 (Command Deck)' : 'Command Deck'),
                          ('flight-hud', isZh ? '飞行平视仪 (Flight HUD)' : 'Flight HUD'),
                          ('classic', isZh ? '经典看板 (Classic)' : 'Classic'),
                          ('minimal', isZh ? '极简视图 (Minimal)' : 'Minimal'),
                        ],
                        (v) => setState(() => _skin = v),
                      ),
                      const SizedBox(height: 12),
                      _dropdown(
                        p,
                        isZh ? '色彩主题' : 'Theme Mode',
                        _theme,
                        [
                          ('system', isZh ? '跟随系统 (System)' : 'System'),
                          ('dark', isZh ? '深色 (Dark)' : 'Dark'),
                          ('oled', isZh ? 'OLED 纯黑' : 'OLED Black'),
                          ('light', isZh ? '浅色 (Light)' : 'Light'),
                        ],
                        (v) => setState(() => _theme = v),
                      ),
                      const SizedBox(height: 12),
                      _dropdown(
                        p,
                        isZh ? '界面语言' : 'Language',
                        _lang,
                        const [('zh-CN', '简体中文'), ('en', 'English')],
                        (v) => setState(() => _lang = v),
                      ),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: p.surfaceAlt,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: p.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.cloud_sync_rounded, size: 16, color: p.accent),
                                const SizedBox(width: 6),
                                Text(
                                  isZh ? '多端配置云同步 (Hub Prefs Sync)' : 'Multi-Device Hub Prefs Sync',
                                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.text),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              isZh
                                  ? '同步磁贴布局、隐藏卡片、皮肤/主题、语言与自定义置顶覆写规则至配对 Hub (Rev #${s?.pilotPrefsRevision ?? 0})。'
                                  : 'Sync Bento layout, hidden cards, skin/theme, language & rule overrides with paired Hub (Rev #${s?.pilotPrefsRevision ?? 0}).',
                              style: TextStyle(fontSize: 11.5, color: p.muted),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: ctrl.busy
                                      ? null
                                      : () => ctrl.runAction(
                                            () => ctrl.client.syncPilotPrefs('push'),
                                            okNote: isZh ? '已推送本机偏好至 Hub' : 'Preferences pushed to Hub',
                                          ),
                                  icon: const Icon(Icons.cloud_upload_outlined, size: 15),
                                  label: Text(isZh ? '推送到 Hub' : 'Push to Hub'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: ctrl.busy
                                      ? null
                                      : () => ctrl.runAction(
                                            () async {
                                              await ctrl.client.syncPilotPrefs('pull');
                                              _loaded = false;
                                            },
                                            okNote: isZh ? '已从 Hub 拉取最新偏好' : 'Preferences pulled from Hub',
                                          ),
                                  icon: const Icon(Icons.cloud_download_outlined, size: 15),
                                  label: Text(isZh ? '从 Hub 拉取' : 'Pull from Hub'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: p.surfaceAlt,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: p.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.system_update_alt_rounded, size: 16, color: p.accent),
                                const SizedBox(width: 6),
                                Text(
                                  'FTL Nav Pilot v${ctrl.overview?.version ?? '0.3.0-beta.1'}',
                                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.text),
                                ),
                                const Spacer(),
                                OutlinedButton(
                                  onPressed: ctrl.checkingUpdate ? null : () => ctrl.runUpdateCheck(),
                                  child: Text(ctrl.checkingUpdate ? (isZh ? '检查中...' : 'Checking...') : (isZh ? '检查更新' : 'Check Updates')),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            _textField(
                              p,
                              isZh ? '更新源 URL（留空使用官方 GitHub Releases）' : 'Update Channel URL (blank = GitHub Releases)',
                              _updateUrlCtrl,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _textField(p, isZh ? '本地混合端口 (Mixed Port)' : 'Mixed Port', _portCtrl),
                      const SizedBox(height: 10),
                      _textField(p, isZh ? 'Mihomo 内核路径（留空自动探测）' : 'Mihomo Path (blank = auto)', _mihomoCtrl),
                      const SizedBox(height: 10),
                      _textField(p, isZh ? '离线 GeoIP (.mmdb) 路径' : 'Offline GeoIP MMDB Path', _mmdbCtrl),
                      const SizedBox(height: 10),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _closeToTray,
                        title: Text(isZh ? '关闭窗口时最小化到系统托盘' : 'Minimize to tray on close', style: TextStyle(fontSize: 12.5, color: p.text)),
                        onChanged: (v) => setState(() => _closeToTray = v ?? true),
                      ),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _startMinimized,
                        title: Text(isZh ? '启动时静默最小化到系统托盘' : 'Start minimized to system tray', style: TextStyle(fontSize: 12.5, color: p.text)),
                        onChanged: (v) => setState(() => _startMinimized = v ?? false),
                      ),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _globalHotkeys,
                        title: Text(
                          isZh ? '桌面全局快捷键 (Ctrl+Alt+P 代理 / Ctrl+Alt+M 模式)' : 'Global Hotkeys (Ctrl+Alt+P proxy / Ctrl+Alt+M mode)',
                          style: TextStyle(fontSize: 12.5, color: p.text),
                        ),
                        onChanged: (v) => setState(() => _globalHotkeys = v ?? true),
                      ),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _tunKillSwitch,
                        title: Text(isZh ? '启用 TUN Kill Switch 异常断流告警保护' : 'Enable TUN Kill Switch guard', style: TextStyle(fontSize: 12.5, color: p.text)),
                        onChanged: (v) => setState(() => _tunKillSwitch = v ?? false),
                      ),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _autoStart,
                        title: Text(isZh ? '开机自动启动' : 'Auto-start on login', style: TextStyle(fontSize: 12.5, color: p.text)),
                        onChanged: (v) => setState(() => _autoStart = v ?? false),
                      ),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _allowLan,
                        title: Text(isZh ? '允许局域网设备代理 (allow-lan)' : 'Allow LAN', style: TextStyle(fontSize: 12.5, color: p.text)),
                        onChanged: (v) => setState(() => _allowLan = v ?? false),
                      ),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _dnsCapture,
                        title: Text(isZh ? '启用实时 DNS 查询日志捕获' : 'Enable live DNS capture', style: TextStyle(fontSize: 12.5, color: p.text)),
                        onChanged: (v) => setState(() => _dnsCapture = v ?? false),
                      ),
                      const Divider(height: 18),
                      Text(
                        isZh ? 'Android VPN 分应用代理、IPv6 与快捷磁贴 (009-C2)' : 'Android Per-App Proxy, IPv6 & Quick Tile (009-C2)',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.accent),
                      ),
                      const SizedBox(height: 8),
                      _dropdown(
                        p,
                        isZh ? '分应用代理模式' : 'Per-App Proxy Mode',
                        _perAppMode,
                        [
                          ('all', isZh ? '代理全部应用 (默认)' : 'All Apps (Default)'),
                          ('bypass', isZh ? '黑名单：绕过所选应用 (直连)' : 'Blacklist: Bypass Selected'),
                          ('only', isZh ? '白名单：仅代理所选应用' : 'Whitelist: Only Selected'),
                        ],
                        (v) => setState(() => _perAppMode = v),
                      ),
                      const SizedBox(height: 6),
                      if (_perAppMode != 'all')
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => _openPerAppPickerDialog(context, p, isZh),
                              icon: const Icon(Icons.apps_rounded, size: 15),
                              label: Text(
                                isZh
                                    ? '选择应用 (${_perAppPackages.length} 已选)'
                                    : 'Pick Apps (${_perAppPackages.length})',
                              ),
                            ),
                            if (_perAppPackages.isNotEmpty)
                              TextButton(
                                onPressed: () => setState(() => _perAppPackages = []),
                                child: Text(isZh ? '清空' : 'Clear'),
                              ),
                          ],
                        ),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _androidIpv6,
                        title: Text(
                          isZh ? 'Android TUN 启用 IPv6 路由 (::/0)' : 'Enable Android TUN IPv6 routing (::/0)',
                          style: TextStyle(fontSize: 12.5, color: p.text),
                        ),
                        onChanged: (v) => setState(() => _androidIpv6 = v ?? false),
                      ),
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: p.accent),
                        onPressed: ctrl.busy || s == null
                            ? null
                            : () {
                                final port = int.tryParse(_portCtrl.text.trim()) ?? s.mixedPort;
                                final next = s.toJsonWith(
                                  mixedPort: port,
                                  mihomoBinaryPath: _mihomoCtrl.text.trim().isEmpty ? null : _mihomoCtrl.text.trim(),
                                  clearMihomo: _mihomoCtrl.text.trim().isEmpty,
                                  geoipMmdbPath: _mmdbCtrl.text.trim().isEmpty ? null : _mmdbCtrl.text.trim(),
                                  clearGeoip: _mmdbCtrl.text.trim().isEmpty,
                                  skin: _skin,
                                  themeMode: _theme,
                                  language: _lang,
                                  allowLan: _allowLan,
                                  dnsCapture: _dnsCapture,
                                  autoStart: _autoStart,
                                  closeToTray: _closeToTray,
                                  startMinimized: _startMinimized,
                                  tunKillSwitch: _tunKillSwitch,
                                  globalHotkeysEnabled: _globalHotkeys,
                                  updateChannelUrl: _updateUrlCtrl.text.trim().isEmpty ? null : _updateUrlCtrl.text.trim(),
                                  clearUpdateUrl: _updateUrlCtrl.text.trim().isEmpty,
                                  androidPerAppMode: _perAppMode,
                                  androidPerAppPackages: _perAppPackages,
                                  androidIpv6Enabled: _androidIpv6,
                                );
                                ctrl.runAction(() async {
                                  await ctrl.client.updateSettings(next);
                                  if (Platform.isWindows) {
                                    await _winChannel.invokeMethod('setGlobalHotkeys', {'enabled': _globalHotkeys}).catchError((_) {});
                                  }
                                  if (Platform.isAndroid) {
                                    await AndroidVpnBridge.saveVpnPrefs(
                                      mixedPort: port,
                                      perAppMode: _perAppMode,
                                      selectedPackages: _perAppPackages,
                                      ipv6Enabled: _androidIpv6,
                                    );
                                  }
                                }, okNote: isZh ? '设置已保存' : 'Settings saved');
                              },
                        icon: const Icon(Icons.save_rounded, size: 15),
                        label: Text(isZh ? '保存设置' : 'Save Settings'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _dropdown(PilotPalette p, String label, String val, List<(String, String)> items, ValueChanged<String> onChanged) {
    final safeVal = items.any((i) => i.$1 == val) ? val : items.first.$1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, color: p.muted)),
        const SizedBox(height: 5),
        DropdownButtonFormField<String>(
          initialValue: safeVal,
          dropdownColor: p.surface,
          style: TextStyle(fontSize: 13, color: p.text),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: p.surfaceAlt,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: p.border)),
          ),
          items: [for (final i in items) DropdownMenuItem(value: i.$1, child: Text(i.$2))],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ],
    );
  }

  Widget _textField(PilotPalette p, String label, TextEditingController c) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: p.muted)),
          const SizedBox(height: 5),
          TextField(
            controller: c,
            style: TextStyle(fontSize: 13, color: p.text),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: p.surfaceAlt,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide(color: p.border)),
            ),
          ),
        ],
      );
}
