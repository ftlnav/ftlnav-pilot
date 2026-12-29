import 'package:flutter/material.dart';

import '../models.dart';
import '../pilot_controller.dart';
import '../widgets/sparkline_card.dart';

class ProxiesPage extends StatefulWidget {
  final PilotPalette palette;
  final PilotController ctrl;

  const ProxiesPage({super.key, required this.palette, required this.ctrl});

  @override
  State<ProxiesPage> createState() => _ProxiesPageState();
}

class _ProxiesPageState extends State<ProxiesPage> {
  String _selectedGroup = '';
  String _search = '';
  String _regionFilter = 'ALL';
  String _sortMode = 'default'; // default | delay | name

  static String _inferRegion(String name) {
    final u = name.toUpperCase();
    if (u == 'DIRECT' || u == 'REJECT') return 'SYS';
    if (u.contains('LAX') || u.contains('US') || u.contains('AMERICA') || u.contains('LOS ANGELES') || u.contains('BAY 94')) {
      return 'US';
    }
    if (u.contains('JP') || u.contains('TOKYO') || u.contains('OSAKA')) return 'JP';
    if (u.contains('SG') || u.contains('SINGAPORE')) return 'SG';
    if (u.contains('HK') || u.contains('HONG KONG')) return 'HK';
    if (u.contains('DE') || u.contains('FRANKFURT') || u.contains('EU') || u.contains('UK') || u.contains('NL')) {
      return 'EU';
    }
    return 'OTHER';
  }

  static bool _isAutoGroup(String? proxyType) {
    final t = (proxyType ?? '').toLowerCase();
    return t.contains('urltest') ||
        t.contains('url-test') ||
        t.contains('fallback') ||
        t.contains('loadbalance') ||
        t.contains('load-balance');
  }

  String _resolveLeafExit(String? target, Map<String, ProxyNodeInfo> byName, {int depth = 0}) {
    if (target == null || target.isEmpty || depth > 5) return target ?? '—';
    final next = byName[target];
    if (next == null || next.all.isEmpty || next.now == null || next.now == target) {
      return target;
    }
    return _resolveLeafExit(next.now, byName, depth: depth + 1);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final ctrl = widget.ctrl;
    final isZh = ctrl.isZh;
    final groups = ctrl.proxies.where((g) => g.all.isNotEmpty).toList();
    final byName = {for (final n in ctrl.proxies) n.name: n};

    if (groups.isEmpty) {
      return Center(
        child: Text(
          isZh ? '请先在「配置」中导入配置并在首页启动代理内核' : 'Import a profile and start the proxy core first',
          style: TextStyle(color: p.muted, fontSize: 13.5),
        ),
      );
    }

    final activeGroup = groups.firstWhere(
      (g) => g.name == _selectedGroup,
      orElse: () => groups.firstWhere(
        (g) => g.logicalSlot == 'proxy' || g.name == 'GLOBAL',
        orElse: () => groups.first,
      ),
    );

    final isAuto = _isAutoGroup(activeGroup.proxyType);
    final resolvedLeaf = _resolveLeafExit(activeGroup.now, byName);

    final presentRegions = <String>{'ALL'};
    for (final name in activeGroup.all) {
      presentRegions.add(_inferRegion(name));
    }
    final regionOrder = ['ALL', 'US', 'JP', 'SG', 'HK', 'EU', 'OTHER', 'SYS']
        .where(presentRegions.contains)
        .toList();

    final q = _search.trim().toLowerCase();
    final targets = activeGroup.all.where((name) {
      if (_regionFilter != 'ALL' && _inferRegion(name) != _regionFilter) return false;
      if (q.isEmpty) return true;
      final info = byName[name];
      return name.toLowerCase().contains(q) || (info?.proxyType.toLowerCase().contains(q) ?? false);
    }).toList();

    if (_sortMode == 'delay') {
      targets.sort((a, b) {
        final da = ctrl.delayMap[a] ?? byName[a]?.delayMs;
        final db = ctrl.delayMap[b] ?? byName[b]?.delayMs;
        final va = (da != null && da > 0) ? da : 999999;
        final vb = (db != null && db > 0) ? db : 999999;
        return va.compareTo(vb);
      });
    } else if (_sortMode == 'name') {
      targets.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Group pill tabs
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final g in groups)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () => setState(() {
                      _selectedGroup = g.name;
                      _regionFilter = 'ALL';
                    }),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                      decoration: BoxDecoration(
                        color: activeGroup.name == g.name ? p.accent : p.surface,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: activeGroup.name == g.name ? p.accent : p.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            g.name,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: activeGroup.name == g.name ? Colors.white : p.text,
                            ),
                          ),
                          if (_isAutoGroup(g.proxyType)) ...[
                            const SizedBox(width: 5),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: activeGroup.name == g.name
                                    ? Colors.white.withValues(alpha: 0.22)
                                    : p.accentSoft,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                g.proxyType.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: activeGroup.name == g.name ? Colors.white : p.accent,
                                ),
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
        const SizedBox(height: 8),

        // 009-I Active Group Info + Search + Region Filter + Sort + Batch Test Bar
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: p.surfaceAlt,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(isAuto ? Icons.auto_awesome_rounded : Icons.tune_rounded, size: 13, color: p.accent),
                  const SizedBox(width: 5),
                  Text(
                    isAuto
                        ? (isZh ? '自动策略 (${activeGroup.proxyType}) · 当前落地: $resolvedLeaf' : 'Auto (${activeGroup.proxyType}) · Active: $resolvedLeaf')
                        : (isZh ? '当前落地: $resolvedLeaf' : 'Active Exit: $resolvedLeaf'),
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: p.text),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 190,
              child: TextField(
                onChanged: (v) => setState(() => _search = v),
                style: TextStyle(fontSize: 12, color: p.text),
                decoration: InputDecoration(
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                  prefixIcon: Icon(Icons.search_rounded, size: 15, color: p.muted),
                  hintText: isZh ? '搜索节点 / 协议...' : 'Search node / protocol...',
                  hintStyle: TextStyle(fontSize: 12, color: p.muted),
                  filled: true,
                  fillColor: p.surfaceAlt,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: p.border)),
                ),
              ),
            ),
            if (regionOrder.length > 2)
              for (final reg in regionOrder)
                ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  label: Text(reg == 'ALL' ? (isZh ? '全部' : 'All') : reg, style: const TextStyle(fontSize: 11)),
                  selected: _regionFilter == reg,
                  onSelected: (_) => setState(() => _regionFilter = reg),
                ),
            OutlinedButton.icon(
              onPressed: () => setState(() {
                _sortMode = _sortMode == 'default' ? 'delay' : (_sortMode == 'delay' ? 'name' : 'default');
              }),
              icon: const Icon(Icons.sort_rounded, size: 15),
              label: Text(_sortMode == 'delay'
                  ? (isZh ? '按延迟' : 'By Delay')
                  : _sortMode == 'name'
                      ? (isZh ? '按名称' : 'By Name')
                      : (isZh ? '默认排序' : 'Default')),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: p.accent),
              onPressed: ctrl.batchTesting ? null : () => ctrl.batchTestGroup(activeGroup.name),
              icon: const Icon(Icons.bolt_rounded, size: 15),
              label: Text(ctrl.batchTesting ? (isZh ? '测速中…' : 'Testing…') : (isZh ? '一键测速' : 'Test All')),
            ),
          ],
        ),
        const SizedBox(height: 10),

        // High-density smooth GPU grid
        Expanded(
          child: targets.isEmpty
              ? Center(
                  child: Text(
                    isZh ? '没有匹配的节点，请清空搜索或切换地区筛选' : 'No nodes match the current filter',
                    style: TextStyle(color: p.muted, fontSize: 13),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final cols = constraints.maxWidth > 1100 ? 4 : (constraints.maxWidth > 720 ? 3 : 2);
                    return GridView.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 2.25,
                      ),
                      itemCount: targets.length,
                      itemBuilder: (ctx, idx) {
                        final name = targets[idx];
                        final info = byName[name];
                        final selected = activeGroup.now == name;
                        final testing = ctrl.testingNodes.contains(name);
                        final ms = ctrl.delayMap[name] ?? info?.delayMs;
                        final delayText = testing
                            ? '…'
                            : ms == null
                                ? (isZh ? '测速' : 'Test')
                                : ms < 0
                                    ? (isZh ? '超时' : 'Fail')
                                    : '$ms ms';
                        final delayColor = testing
                            ? p.accent
                            : ms == null
                                ? p.muted
                                : ms < 0
                                    ? p.danger
                                    : ms < 250
                                        ? p.good
                                        : ms < 700
                                            ? p.warn
                                            : p.danger;

                        return InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: isAuto
                              ? null
                              : () => ctrl.runAction(() => ctrl.client.selectProxy(activeGroup.name, name)),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: selected ? p.accentSoft : p.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: selected ? p.accent : p.border, width: selected ? 1.5 : 1),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        name,
                                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: p.text),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (selected) Icon(Icons.check_circle_rounded, size: 17, color: p.accent),
                                  ],
                                ),
                                const Spacer(),
                                Row(
                                  children: [
                                    Text(
                                      '${info?.proxyType ?? 'Node'} · ${_inferRegion(name)}',
                                      style: TextStyle(fontSize: 11, color: p.muted),
                                    ),
                                    const Spacer(),
                                    InkWell(
                                      borderRadius: BorderRadius.circular(6),
                                      onTap: testing ? null : () => ctrl.testNodeDelay(name),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                        child: Text(
                                          delayText,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: delayColor,
                                            fontFeatures: const [FontFeature.tabularFigures()],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }
}
