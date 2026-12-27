import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'sparkline_card.dart';

/// Descriptor for a draggable Bento magnet tile inside the 12-column dashboard grid.
class BentoMagnetTile {
  final String id;
  final String labelZh;
  final String labelEn;
  final int colSpan; // Out of 12 columns (e.g., 3, 4, 6, 8)
  final double minHeight;
  final bool expandVertical;
  final Widget Function(BuildContext context, bool editMode) builder;

  const BentoMagnetTile({
    required this.id,
    required this.labelZh,
    required this.labelEn,
    required this.colSpan,
    required this.minHeight,
    this.expandVertical = false,
    required this.builder,
  });
}

/// 12-column magnetic Bento grid supporting arbitrary drag-and-drop reordering,
/// per-tile visibility toggling, equal-height row packing, and smooth responsive
/// resizing across arbitrary window dimensions without overflow.
class BentoMagnetGrid extends StatefulWidget {
  final PilotPalette palette;
  final bool isZh;
  final List<BentoMagnetTile> tiles;
  final List<String> order;
  final Set<String> hiddenIds;
  final bool editMode;
  final ValueChanged<List<String>> onReorder;
  final ValueChanged<String> onToggleHide;
  final VoidCallback onToggleEditMode;
  final VoidCallback onResetLayout;

  const BentoMagnetGrid({
    super.key,
    required this.palette,
    required this.isZh,
    required this.tiles,
    required this.order,
    required this.hiddenIds,
    required this.editMode,
    required this.onReorder,
    required this.onToggleHide,
    required this.onToggleEditMode,
    required this.onResetLayout,
  });

  @override
  State<BentoMagnetGrid> createState() => _BentoMagnetGridState();
}

class _BentoMagnetGridState extends State<BentoMagnetGrid> {
  String? _hoveredTargetId;
  String? _draggingId;

  List<BentoMagnetTile> _orderedVisibleTiles() {
    final byId = {for (final t in widget.tiles) t.id: t};
    final seen = <String>{};
    final out = <BentoMagnetTile>[];
    for (final id in widget.order) {
      final t = byId[id];
      if (t != null && seen.add(id) && !widget.hiddenIds.contains(id)) {
        out.add(t);
      }
    }
    for (final t in widget.tiles) {
      if (seen.add(t.id) && !widget.hiddenIds.contains(t.id)) {
        out.add(t);
      }
    }
    return out;
  }

  void _moveTile(String draggedId, String targetId) {
    if (draggedId == targetId) return;
    final allIds = [
      ...widget.order.where((id) => widget.tiles.any((t) => t.id == id)),
      ...widget.tiles.map((t) => t.id).where((id) => !widget.order.contains(id)),
    ];
    final fromIdx = allIds.indexOf(draggedId);
    final toIdx = allIds.indexOf(targetId);
    if (fromIdx < 0 || toIdx < 0) return;
    final next = List<String>.from(allIds);
    final item = next.removeAt(fromIdx);
    next.insert(toIdx, item);
    widget.onReorder(next);
  }

  /// Packs tiles into visual rows summing to <= 12 columns (or <= 6 on narrow desktops).
  List<List<BentoMagnetTile>> _packRows(List<BentoMagnetTile> items, int maxCols) {
    final rows = <List<BentoMagnetTile>>[];
    var current = <BentoMagnetTile>[];
    var used = 0;
    for (final item in items) {
      final effSpan = maxCols == 12
          ? item.colSpan
          : (item.colSpan >= 6 ? 6 : 3);
      if (current.isNotEmpty && used + effSpan > maxCols) {
        rows.add(current);
        current = <BentoMagnetTile>[];
        used = 0;
      }
      current.add(item);
      used += effSpan;
    }
    if (current.isNotEmpty) rows.add(current);
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final isZh = widget.isZh;
    final visible = _orderedVisibleTiles();
    final hiddenTiles = widget.tiles.where((t) => widget.hiddenIds.contains(t.id)).toList();

    return Column(
      children: [
        // Compact magnetic layout toolbar (28px)
        Padding(
          padding: const EdgeInsets.only(bottom: 7),
          child: Row(
            children: [
              if (widget.editMode)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: p.accentSoft,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: p.accent.withValues(alpha: 0.55)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.drag_indicator_rounded, size: 13, color: p.accent),
                      const SizedBox(width: 4),
                      Text(
                        isZh ? '磁贴排版模式：拖拽任意卡片互换位置' : 'Magnet Edit: Drag any tile to reorder',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.accent),
                      ),
                    ],
                  ),
                )
              else
                Text(
                  isZh ? '驾驶舱 · 可按住磁贴右上角握把自由拖拽排版' : 'Cockpit · Drag any tile grip to reorder',
                  style: TextStyle(fontSize: 11, color: p.muted),
                ),
              const Spacer(),
              if (widget.editMode || hiddenTiles.isNotEmpty || widget.order.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(7),
                    onTap: widget.onResetLayout,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: p.surfaceAlt,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: p.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.restart_alt_rounded, size: 13, color: p.muted),
                          const SizedBox(width: 4),
                          Text(
                            isZh ? '恢复默认' : 'Reset',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.text),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              InkWell(
                borderRadius: BorderRadius.circular(7),
                onTap: widget.onToggleEditMode,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: widget.editMode ? p.accent : p.surfaceAlt,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: widget.editMode ? p.accent : p.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        widget.editMode ? Icons.check_rounded : Icons.dashboard_customize_outlined,
                        size: 13,
                        color: widget.editMode ? Colors.white : p.accent,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        widget.editMode ? (isZh ? '完成排版' : 'Done') : (isZh ? '排列磁贴' : 'Edit Tiles'),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: widget.editMode ? Colors.white : p.text,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),

        // Hidden tiles restore chips (shown when any card is hidden)
        if (hiddenTiles.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 7),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final ht in hiddenTiles)
                    InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => widget.onToggleHide(ht.id),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                        decoration: BoxDecoration(
                          color: p.surfaceAlt,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: p.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.add_rounded, size: 13, color: p.accent),
                            const SizedBox(width: 3),
                            Text(
                              isZh ? '恢复 ${ht.labelZh}' : 'Show ${ht.labelEn}',
                              style: TextStyle(fontSize: 11, color: p.text, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),

        // Responsive 12-column magnetic rows
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              const gap = 10.0;
              final maxCols = constraints.maxWidth >= 980 ? 12 : 6;
              final rows = _packRows(visible, maxCols);
              final naturalHeights = <double>[
                for (final row in rows)
                  row.fold<double>(64.0, (m, t) => math.max(m, t.minHeight)),
              ];
              final totalGaps = rows.length > 1 ? gap * (rows.length - 1) : 0.0;
              final naturalTotal = naturalHeights.fold<double>(0.0, (a, b) => a + b) + totalGaps;
              final extraSpace = math.max(0.0, constraints.maxHeight - naturalTotal);

              // Distribute remaining vertical viewport space to rows containing expandable tiles (e.g. Activity / Groups)
              final expandIndices = <int>[
                for (var i = 0; i < rows.length; i++)
                  if (rows[i].any((t) => t.expandVertical)) i,
              ];
              final rowHeights = List<double>.from(naturalHeights);
              if (extraSpace > 0 && expandIndices.isNotEmpty) {
                final perRow = extraSpace / expandIndices.length;
                for (final idx in expandIndices) {
                  rowHeights[idx] += perRow;
                }
              }

              final content = Column(
                children: [
                  for (var r = 0; r < rows.length; r++) ...[
                    if (r > 0) const SizedBox(height: gap),
                    SizedBox(
                      height: rowHeights[r],
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var c = 0; c < rows[r].length; c++) ...[
                            if (c > 0) const SizedBox(width: gap),
                            Expanded(
                              flex: maxCols == 12
                                  ? rows[r][c].colSpan
                                  : (rows[r][c].colSpan >= 6 ? 6 : 3),
                              child: _buildMagnetTile(context, rows[r][c], rowHeights[r], constraints.maxWidth),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              );

              // Scroll smoothly when window is resized very short (e.g. 960x640); lock cleanly when full viewport fits
              if (naturalTotal > constraints.maxHeight + 1.0) {
                return SingleChildScrollView(child: content);
              }
              return content;
            },
          ),
        ),
      ],
    );
  }

  Widget _buildMagnetTile(BuildContext context, BentoMagnetTile tile, double rowHeight, double viewportWidth) {
    final p = widget.palette;
    final isHovered = _hoveredTargetId == tile.id && _draggingId != null && _draggingId != tile.id;
    final isDragging = _draggingId == tile.id;

    Widget buildFeedback() => Material(
          color: Colors.transparent,
          elevation: 16,
          borderRadius: BorderRadius.circular(14),
          child: Opacity(
            opacity: 0.9,
            child: SizedBox(
              width: math.min(360.0, viewportWidth * 0.36),
              height: math.min(rowHeight, 160.0),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.accent, width: 2),
                ),
                child: Row(
                  children: [
                    Icon(Icons.drag_indicator_rounded, color: p.accent, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.isZh ? tile.labelZh : tile.labelEn,
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: p.text),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

    final innerCard = tile.builder(context, widget.editMode);

    final tileStack = Stack(
      children: [
        Positioned.fill(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(p.isHud ? 7 : 14),
              border: isHovered
                  ? Border.all(color: p.accent, width: 2.2)
                  : widget.editMode
                      ? Border.all(color: p.accent.withValues(alpha: 0.38), width: 1.2)
                      : null,
            ),
            child: Opacity(opacity: isDragging ? 0.38 : 1.0, child: innerCard),
          ),
        ),
        // Always-available subtle drag grip in top-right (or full-card drag + hide in edit mode)
        Positioned(
          top: 4,
          right: 4,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.editMode)
                Tooltip(
                  message: widget.isZh ? '隐藏此磁贴' : 'Hide tile',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => widget.onToggleHide(tile.id),
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      margin: const EdgeInsets.only(right: 3),
                      decoration: BoxDecoration(
                        color: p.surfaceAlt.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: p.border),
                      ),
                      child: Icon(Icons.visibility_off_outlined, size: 12, color: p.muted),
                    ),
                  ),
                ),
              Draggable<String>(
                data: tile.id,
                feedback: buildFeedback(),
                onDragStarted: () => setState(() => _draggingId = tile.id),
                onDragEnd: (_) => setState(() {
                  _draggingId = null;
                  _hoveredTargetId = null;
                }),
                child: Tooltip(
                  message: widget.isZh ? '按住拖拽磁贴位置' : 'Drag tile to reorder',
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: Container(
                      key: ValueKey('grip-${tile.id}'),
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: widget.editMode ? p.accentSoft : p.surfaceAlt.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Icon(
                        Icons.drag_indicator_rounded,
                        size: 13,
                        color: widget.editMode ? p.accent : p.muted.withValues(alpha: 0.7),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    final draggableTile = widget.editMode
        ? Draggable<String>(
            data: tile.id,
            feedback: buildFeedback(),
            onDragStarted: () => setState(() => _draggingId = tile.id),
            onDragEnd: (_) => setState(() {
              _draggingId = null;
              _hoveredTargetId = null;
            }),
            child: MouseRegion(cursor: SystemMouseCursors.grab, child: tileStack),
          )
        : tileStack;

    return DragTarget<String>(
      key: ValueKey('tile-${tile.id}'),
      onWillAcceptWithDetails: (d) {
        if (d.data != tile.id) {
          if (_hoveredTargetId != tile.id) {
            setState(() => _hoveredTargetId = tile.id);
          }
          return true;
        }
        return false;
      },
      onLeave: (_) {
        if (_hoveredTargetId == tile.id) {
          setState(() => _hoveredTargetId = null);
        }
      },
      onAcceptWithDetails: (d) {
        setState(() {
          _hoveredTargetId = null;
          _draggingId = null;
        });
        _moveTile(d.data, tile.id);
      },
      builder: (context, _, __) => draggableTile,
    );
  }
}
