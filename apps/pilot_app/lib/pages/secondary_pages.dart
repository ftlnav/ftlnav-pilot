import 'dart:io';
import 'package:flutter/material.dart';

import '../android_vpn_bridge.dart';
import '../models.dart';
import '../pilot_controller.dart';
import '../widgets/sparkline_card.dart';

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
                    itemExtent: 34,
                    itemBuilder: (_, idx) {
                      final r = rows[idx];
                      final color = r.disposition == 'PROXY'
                          ? p.good
                          : r.disposition == 'REJECT'
                              ? p.danger
                              : p.accent;
                      return Container(
                        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.border.withValues(alpha: 0.35)))),
                        child: Row(
                          children: [
                            SizedBox(width: 120, child: Text(r.processName.isEmpty ? 'loopback' : r.processName, style: TextStyle(fontSize: 12, color: p.muted), overflow: TextOverflow.ellipsis)),
                            Expanded(flex: 3, child: Text(r.destinationPort.isNotEmpty ? '${r.host}:${r.destinationPort}' : r.host, style: TextStyle(fontSize: 12.5, color: p.text), overflow: TextOverflow.ellipsis)),
                            SizedBox(width: 72, child: Text(r.network, style: TextStyle(fontSize: 11.5, color: p.muted))),
                            SizedBox(width: 130, child: Text(r.exitNode, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color), overflow: TextOverflow.ellipsis)),
                            SizedBox(width: 80, child: Text('↓ ${formatBytes(r.downloadBytes)}', textAlign: TextAlign.right, style: TextStyle(fontSize: 11.5, color: p.muted))),
                            SizedBox(width: 80, child: Text('↑ ${formatBytes(r.uploadBytes)}', textAlign: TextAlign.right, style: TextStyle(fontSize: 11.5, color: p.muted))),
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

class ToolsPage extends StatelessWidget {
  final PilotPalette palette;
  final PilotController ctrl;

  const ToolsPage({super.key, required this.palette, required this.ctrl});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final ov = ctrl.overview;
    final isZh = ctrl.isZh;

    return BentoCard(
      palette: p,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.terminal_rounded, size: 16, color: p.accent),
              const SizedBox(width: 8),
              Text(isZh ? '运行日志与诊断工具' : 'Logs & Diagnostics',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: p.text)),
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
                label: Text(isZh ? '全量探测服务' : 'Probe All Services'),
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
              _diagChip(p, 'UI Engine', 'Flutter GPU Native (Win32)'),
              _diagChip(p, 'Core Runtime', 'In-Process Rust FFI (${ctrl.client.ffiVersion ?? '0.2.0-alpha.1'}) · ${ov?.engine.version ?? 'mihomo'}'),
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
      ),
    );
  }

  Widget _diagChip(PilotPalette p, String k, String v) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: p.surfaceAlt,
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
  String _skin = 'command-deck';
  String _theme = 'dark';
  String _lang = 'zh-CN';
  bool _allowLan = false;
  bool _dnsCapture = false;
  bool _autoStart = false;
  bool _closeToTray = true;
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
    _skin = s.skin;
    _theme = s.themeMode;
    _lang = s.language;
    _allowLan = s.allowLan;
    _dnsCapture = s.dnsCapture;
    _autoStart = s.autoStart;
    _closeToTray = s.closeToTray;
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
            Text(isZh ? '外观、内核与网络设置' : 'Appearance, Engine & Network Settings',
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
                        title: Text(isZh ? '关闭窗口时保持后台托盘配置（与主设置同步）' : 'Minimize to tray on close', style: TextStyle(fontSize: 12.5, color: p.text)),
                        onChanged: (v) => setState(() => _closeToTray = v ?? true),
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
                      Text(
                        isZh
                            ? '提示：在 Android 下拉控制中心点击编辑，即可添加「FTL Nav Pilot」系统快捷磁贴一键开关 VPN。'
                            : 'Tip: Edit Android Quick Settings shade to add the FTL Nav Pilot one-tap VPN tile.',
                        style: TextStyle(fontSize: 11, color: p.muted),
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
                                  androidPerAppMode: _perAppMode,
                                  androidPerAppPackages: _perAppPackages,
                                  androidIpv6Enabled: _androidIpv6,
                                );
                                ctrl.runAction(() async {
                                  await ctrl.client.updateSettings(next);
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
