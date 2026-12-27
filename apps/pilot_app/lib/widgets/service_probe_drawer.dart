import 'package:flutter/material.dart';

import '../models.dart';
import '../pilot_controller.dart';
import 'sparkline_card.dart';

Color _serviceBadgeColor(String id) {
  switch (id.toLowerCase()) {
    case 'google':
      return const Color(0xFF4285F4);
    case 'github':
      return const Color(0xFF6E7681);
    case 'youtube':
      return const Color(0xFFFF0033);
    case 'chatgpt':
      return const Color(0xFF10A37F);
    case 'claude':
      return const Color(0xFFD97757);
    case 'gemini':
      return const Color(0xFF8B5CF6);
    case 'netflix':
      return const Color(0xFFE50914);
    case 'disney':
      return const Color(0xFF113CCF);
    case 'prime-video':
      return const Color(0xFF00A8E1);
    case 'spotify':
      return const Color(0xFF1DB954);
    case 'tiktok':
      return const Color(0xFFEE1D52);
    case 'discord':
      return const Color(0xFF5865F2);
    case 'bilibili':
      return const Color(0xFFFB7299);
    default:
      return const Color(0xFF3B82F6);
  }
}

class ServiceProbeDrawer extends StatefulWidget {
  final PilotPalette palette;
  final PilotController ctrl;
  final VoidCallback onClose;

  const ServiceProbeDrawer({
    super.key,
    required this.palette,
    required this.ctrl,
    required this.onClose,
  });

  @override
  State<ServiceProbeDrawer> createState() => _ServiceProbeDrawerState();
}

class _ServiceProbeDrawerState extends State<ServiceProbeDrawer> {
  bool _editing = false;
  bool _saving = false;
  List<ServiceProbeEntry> _draft = [];
  final _nameCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();

  void _enterEdit() {
    final catalog = widget.ctrl.overview?.serviceProbesCatalog ?? const [];
    setState(() {
      _draft = catalog.map((e) => e.copyWith()).toList();
      _editing = true;
    });
  }

  Future<void> _saveDraft() async {
    setState(() => _saving = true);
    try {
      await widget.ctrl.client.saveServiceProbes(_draft);
      await widget.ctrl.refreshAll();
      if (mounted) setState(() => _editing = false);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _resetDefaults() async {
    setState(() => _saving = true);
    try {
      await widget.ctrl.client.resetServiceProbes();
      await widget.ctrl.refreshAll();
      final fresh = widget.ctrl.overview?.serviceProbesCatalog ?? const [];
      if (mounted) setState(() => _draft = fresh.map((e) => e.copyWith()).toList());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _addCustom() {
    final name = _nameCtrl.text.trim();
    final url = _urlCtrl.text.trim();
    if (name.isEmpty || !url.startsWith('https://')) return;
    final slug = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '');
    final baseId = slug.isEmpty ? 'svc-${DateTime.now().millisecondsSinceEpoch}' : slug;
    final id = _draft.any((e) => e.id == baseId) ? '$baseId-${DateTime.now().millisecond}' : baseId;
    setState(() {
      _draft.add(ServiceProbeEntry(id: id, name: name, url: url, iconKey: baseId, pinned: false, enabled: true));
      _nameCtrl.clear();
      _urlCtrl.clear();
    });
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final ctrl = widget.ctrl;
    final ov = ctrl.overview;
    final isZh = ctrl.isZh;
    final catalog = ov?.serviceProbesCatalog ?? const [];
    final resultsById = {for (final r in (ov?.serviceProbes ?? const <ServiceProbeResult>[])) r.id: r};
    final syncRaw = ov?.serviceProbesSyncStatus ?? '';
    final syncRev = ov?.serviceProbesRevision ?? 0;
    final syncText = syncRaw.startsWith('synced_hub_rev_')
        ? (isZh ? '已与 FTL Hub 多端同步 · rev #$syncRev (${catalog.length} 项)' : 'Synced with FTL Hub · rev #$syncRev (${catalog.length})')
        : (isZh ? '本地目录 (${catalog.length} 项) · 配对 Hub 后自动多端同步' : 'Local catalog (${catalog.length}) · Auto-syncs with Hub');

    return Material(
      color: p.surface,
      elevation: 18,
      child: Container(
        width: 410,
        decoration: BoxDecoration(
          color: p.surface,
          border: Border(left: BorderSide(color: p.border, width: 1)),
        ),
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.close_rounded, size: 19, color: p.text),
                    onPressed: widget.onClose,
                    tooltip: isZh ? '关闭' : 'Close',
                  ),
                  const SizedBox(width: 4),
                  Text(
                    isZh ? '服务状态' : 'Service Health',
                    style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: p.text),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: ctrl.probingServices
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: p.accent),
                          )
                        : Icon(Icons.bolt_rounded, size: 20, color: p.accent),
                    tooltip: isZh ? '一键全部测速' : 'Test All',
                    onPressed: ctrl.probingServices ? null : () => ctrl.refreshProbes(),
                  ),
                  IconButton(
                    icon: Icon(
                      Icons.tune_rounded,
                      size: 19,
                      color: _editing ? p.accent : p.muted,
                    ),
                    tooltip: _editing ? (isZh ? '退出编辑' : 'Done') : (isZh ? '编辑网址列表' : 'Edit List'),
                    onPressed: () {
                      if (_editing) {
                        setState(() => _editing = false);
                      } else {
                        _enterEdit();
                      }
                    },
                  ),
                ],
              ),
            ),
            // Sync Banner
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: p.surfaceAlt,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.border),
              ),
              child: Row(
                children: [
                  Icon(Icons.cloud_sync_rounded, size: 14, color: p.accent),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      syncText,
                      style: TextStyle(fontSize: 11.5, color: p.muted),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            if (!_editing)
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(14, 2, 14, 14),
                  itemCount: catalog.where((e) => e.enabled).length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (context, idx) {
                    final enabledList = catalog.where((e) => e.enabled).toList();
                    final item = enabledList[idx];
                    final r = resultsById[item.id];
                    final badgeColor = _serviceBadgeColor(item.id);
                    final dotColor = r == null
                        ? p.muted
                        : !r.ok
                            ? p.danger
                            : (r.latencyMs ?? 0) > 800
                                ? p.warn
                                : p.good;
                    final latencyText = r == null
                        ? (isZh ? '待检测' : 'Pending')
                        : !r.ok
                            ? (isZh ? '检测失败' : 'Failed')
                            : '${r.latencyMs ?? 0} ms';
                    final subLine = r?.exitIp != null
                        ? '${r!.exitCountry != null ? '${r.exitCountry} · ' : ''}${r.exitIp}'
                        : (r?.error ?? '—');

                    return InkWell(
                      borderRadius: BorderRadius.circular(11),
                      onTap: () => ctrl.probeOne(item.id),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: p.surfaceAlt,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: p.border.withValues(alpha: 0.7)),
                        ),
                        child: Row(
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Container(
                                  width: 34,
                                  height: 34,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: badgeColor.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: badgeColor.withValues(alpha: 0.45)),
                                  ),
                                  child: Text(
                                    item.name.substring(0, item.name.length >= 2 ? 2 : 1).toUpperCase(),
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: badgeColor),
                                  ),
                                ),
                                Positioned(
                                  right: -2,
                                  bottom: -2,
                                  child: Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      color: dotColor,
                                      shape: BoxShape.circle,
                                      border: Border.all(color: p.surfaceAlt, width: 1.8),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        item.name,
                                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: p.text),
                                      ),
                                      if (item.pinned) ...[
                                        const SizedBox(width: 5),
                                        Icon(Icons.push_pin_rounded, size: 11, color: p.accent),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    subLine,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: r != null && r.ok ? p.good : p.muted,
                                      fontFeatures: const [FontFeature.tabularFigures()],
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              latencyText,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: dotColor,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              )
            else
              Expanded(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                flex: 2,
                                child: TextField(
                                  controller: _nameCtrl,
                                  style: TextStyle(fontSize: 12.5, color: p.text),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    hintText: isZh ? '名称 (如 OpenAI)' : 'Name',
                                    hintStyle: TextStyle(color: p.muted),
                                    filled: true,
                                    fillColor: p.surfaceAlt,
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: p.border)),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                flex: 3,
                                child: TextField(
                                  controller: _urlCtrl,
                                  style: TextStyle(fontSize: 12.5, color: p.text),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    hintText: 'https://...',
                                    hintStyle: TextStyle(color: p.muted),
                                    filled: true,
                                    fillColor: p.surfaceAlt,
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: p.border)),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              FilledButton(
                                onPressed: _addCustom,
                                style: FilledButton.styleFrom(
                                  backgroundColor: p.accent,
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                  minimumSize: Size.zero,
                                ),
                                child: const Icon(Icons.add_rounded, size: 17),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                        itemCount: _draft.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (context, idx) {
                          final item = _draft[idx];
                          return Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            decoration: BoxDecoration(
                              color: p.surfaceAlt,
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(color: p.border),
                            ),
                            child: Row(
                              children: [
                                Checkbox(
                                  value: item.enabled,
                                  visualDensity: VisualDensity.compact,
                                  onChanged: (v) => setState(() => _draft[idx] = item.copyWith(enabled: v ?? true)),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(item.name, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.text)),
                                      Text(item.url, style: TextStyle(fontSize: 11, color: p.muted), overflow: TextOverflow.ellipsis),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: Icon(
                                    item.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                                    size: 16,
                                    color: item.pinned ? p.accent : p.muted,
                                  ),
                                  tooltip: isZh ? '置顶到首页' : 'Pin',
                                  onPressed: () => setState(() => _draft[idx] = item.copyWith(pinned: !item.pinned)),
                                ),
                                IconButton(
                                  icon: Icon(Icons.delete_outline_rounded, size: 16, color: p.danger),
                                  onPressed: () => setState(() => _draft.removeAt(idx)),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(border: Border(top: BorderSide(color: p.border))),
                      child: Row(
                        children: [
                          OutlinedButton.icon(
                            onPressed: _saving ? null : _resetDefaults,
                            icon: const Icon(Icons.restart_alt_rounded, size: 15),
                            label: Text(isZh ? '恢复默认 13 项' : 'Reset 13'),
                          ),
                          const Spacer(),
                          FilledButton.icon(
                            onPressed: _saving ? null : _saveDraft,
                            style: FilledButton.styleFrom(backgroundColor: p.accent),
                            icon: const Icon(Icons.check_rounded, size: 15),
                            label: Text(isZh ? '保存并多端同步' : 'Save & Sync'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
