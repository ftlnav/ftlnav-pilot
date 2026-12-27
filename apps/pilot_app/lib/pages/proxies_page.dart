import 'package:flutter/material.dart';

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
  bool _sortByDelay = false;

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

    final targets = List<String>.from(activeGroup.all);
    if (_sortByDelay) {
      targets.sort((a, b) {
        final da = ctrl.delayMap[a];
        final db = ctrl.delayMap[b];
        final va = (da != null && da > 0) ? da : 999999;
        final vb = (db != null && db > 0) ? db : 999999;
        return va.compareTo(vb);
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Group pill tabs + action controls
        Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final g in groups)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () => setState(() => _selectedGroup = g.name),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                            decoration: BoxDecoration(
                              color: activeGroup.name == g.name ? p.accent : p.surface,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: activeGroup.name == g.name ? p.accent : p.border),
                            ),
                            child: Text(
                              g.name,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: activeGroup.name == g.name ? Colors.white : p.text,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: () => setState(() => _sortByDelay = !_sortByDelay),
              icon: const Icon(Icons.sort_rounded, size: 15),
              label: Text(_sortByDelay ? (isZh ? '默认排序' : 'Default') : (isZh ? '按延迟排序' : 'Sort Delay')),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: p.accent),
              onPressed: ctrl.batchTesting ? null : () => ctrl.batchTestGroup(activeGroup.name),
              icon: const Icon(Icons.bolt_rounded, size: 15),
              label: Text(ctrl.batchTesting ? (isZh ? '测速中…' : 'Testing…') : (isZh ? '一键全部测速' : 'Test All')),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // High-density 3-column smooth GPU grid
        Expanded(
          child: LayoutBuilder(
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
                    onTap: () => ctrl.runAction(() => ctrl.client.selectProxy(activeGroup.name, name)),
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
                                info?.proxyType ?? 'Node',
                                style: TextStyle(fontSize: 11.5, color: p.muted),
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
