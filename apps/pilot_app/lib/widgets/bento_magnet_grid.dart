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

/// 12-column real-time animated magnetic Bento grid.
///
/// Uses absolute `AnimatedPositioned` rects computed from live 12-column row packing:
/// while dragging any tile, surrounding tiles smoothly glide in real time (`240ms`,
/// `Curves.easeOutCubic`) to preview the exact landing layout and highlight the
/// glowing magnetic drop slot before release.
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
  final ScrollController _scrollCtrl = ScrollController();
  final GlobalKey _viewportKey = GlobalKey();
  String? _draggingId;
  List<String>? _previewOrder;
  List<String>? _orderAtDragStart;
  DateTime _lastSwapTime = DateTime.fromMillisecondsSinceEpoch(0);
  String? _lastSwapTargetId;
  Offset? _lastSwapOffset;

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _handleAutoScroll(PointerMoveEvent event) {
    if (_draggingId == null || !_scrollCtrl.hasClients) return;
    final box = _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final localY = box.globalToLocal(event.position).dy;
    const edgeZone = 48.0;
    const step = 14.0;
    final maxScroll = _scrollCtrl.position.maxScrollExtent;
    if (localY < edgeZone && _scrollCtrl.offset > 0) {
      _scrollCtrl.jumpTo((_scrollCtrl.offset - step).clamp(0.0, maxScroll));
    } else if (localY > box.size.height - edgeZone && _scrollCtrl.offset < maxScroll) {
      _scrollCtrl.jumpTo((_scrollCtrl.offset + step).clamp(0.0, maxScroll));
    }
  }

  List<String> _canonicalOrder() {
    final valid = {for (final t in widget.tiles) t.id};
    final out = <String>[];
    final seen = <String>{};
    for (final id in widget.order) {
      if (valid.contains(id) && seen.add(id)) out.add(id);
    }
    for (final t in widget.tiles) {
      if (seen.add(t.id)) out.add(t.id);
    }
    return out;
  }

  List<BentoMagnetTile> _orderedVisibleTiles() {
    final activeOrder = _previewOrder ?? _canonicalOrder();
    final byId = {for (final t in widget.tiles) t.id: t};
    final seen = <String>{};
    final out = <BentoMagnetTile>[];
    for (final id in activeOrder) {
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

  void _liveMoveTile(String draggedId, String targetId, [Offset? pointerOffset]) {
    if (draggedId == targetId) return;
    final now = DateTime.now();
    // Anti-oscillation hysteresis when crossing boundaries of unequal-width tiles:
    // prevent ping-ponging on the same target until either animation settles (260ms)
    // AND the pointer actually moved purposefully (>24px) rather than resting/wiggling.
    if (_lastSwapTargetId == targetId) {
      if (now.difference(_lastSwapTime).inMilliseconds < 260) {
        return;
      }
      if (pointerOffset != null &&
          _lastSwapOffset != null &&
          (pointerOffset - _lastSwapOffset!).distance < 24.0) {
        return;
      }
    }
    final current = List<String>.from(_previewOrder ?? _canonicalOrder());
    final fromIdx = current.indexOf(draggedId);
    final toIdx = current.indexOf(targetId);
    if (fromIdx < 0 || toIdx < 0 || fromIdx == toIdx) return;

    final moved = current.removeAt(fromIdx);
    current.insert(toIdx, moved);
    setState(() {
      _previewOrder = current;
      _lastSwapTime = now;
      _lastSwapTargetId = targetId;
      _lastSwapOffset = pointerOffset;
    });
  }

  void _finishDrag() {
    final finalOrder = _previewOrder;
    final startOrder = _orderAtDragStart;
    setState(() {
      _draggingId = null;
      _previewOrder = null;
      _orderAtDragStart = null;
      _lastSwapTargetId = null;
      _lastSwapOffset = null;
    });
    if (finalOrder != null && startOrder != null) {
      var changed = finalOrder.length != startOrder.length;
      if (!changed) {
        for (var i = 0; i < finalOrder.length; i++) {
          if (finalOrder[i] != startOrder[i]) {
            changed = true;
            break;
          }
        }
      }
      if (changed) {
        widget.onReorder(finalOrder);
      }
    }
  }

  int _effSpanFor(BentoMagnetTile item, int maxCols) {
    if (maxCols >= 12) return item.colSpan;
    if (maxCols >= 6) return item.colSpan >= 6 ? 6 : 3;
    return 1;
  }

  List<List<BentoMagnetTile>> _packRows(List<BentoMagnetTile> items, int maxCols) {
    final rows = <List<BentoMagnetTile>>[];
    var current = <BentoMagnetTile>[];
    var used = 0;
    for (final item in items) {
      final effSpan = _effSpanFor(item, maxCols);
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

  ({Map<String, Rect> rects, double totalHeight}) _computeLayout(
    List<BentoMagnetTile> visible,
    double availWidth,
    double availHeight,
  ) {
    const gap = 10.0;
    final maxCols = availWidth >= 960 ? 12 : (availWidth >= 520 ? 6 : 1);
    final rows = _packRows(visible, maxCols);

    final naturalHeights = <double>[
      for (final row in rows)
        row.fold<double>(60.0, (m, t) => math.max(m, t.minHeight)),
    ];
    final totalGaps = rows.length > 1 ? gap * (rows.length - 1) : 0.0;
    final naturalTotal = naturalHeights.fold<double>(0.0, (a, b) => a + b) + totalGaps;
    final extraSpace = math.max(0.0, availHeight - naturalTotal);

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

    final rects = <String, Rect>{};
    double y = 0.0;
    for (var r = 0; r < rows.length; r++) {
      final row = rows[r];
      final h = rowHeights[r];
      final totalSpan = row.fold<int>(
        0,
        (sum, t) => sum + _effSpanFor(t, maxCols),
      );
      final rowGapTotal = row.length > 1 ? gap * (row.length - 1) : 0.0;
      final usableW = math.max(10.0, availWidth - rowGapTotal);

      double x = 0.0;
      for (var c = 0; c < row.length; c++) {
        final tile = row[c];
        final effSpan = _effSpanFor(tile, maxCols);
        final w = c == row.length - 1
            ? math.max(10.0, availWidth - x)
            : (usableW * (effSpan / totalSpan));
        rects[tile.id] = Rect.fromLTWH(x, y, w, h);
        x += w + gap;
      }
      y += h + (r < rows.length - 1 ? gap : 0.0);
    }

    return (rects: rects, totalHeight: math.max(y, availHeight));
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final isZh = widget.isZh;
    final visible = _orderedVisibleTiles();
    final hiddenTiles = widget.tiles.where((t) => widget.hiddenIds.contains(t.id)).toList();

    return Column(
      children: [
        // Compact magnetic layout toolbar (28px, overflow-safe at all widths)
        Padding(
          padding: const EdgeInsets.only(bottom: 7),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: (widget.editMode || _draggingId != null)
                      ? Container(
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
                              Flexible(
                                child: Text(
                                  _draggingId != null
                                      ? (isZh ? '实时预览磁贴位置中 · 松手即吸附定位' : 'Live magnetic preview · Release to snap')
                                      : (isZh ? '磁贴排版模式：拖拽任意卡片实时预览位置' : 'Magnet Edit: Drag any tile for live reflow'),
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.accent),
                                ),
                              ),
                            ],
                          ),
                        )
                      : Text(
                          isZh ? '驾驶舱 · 按住磁贴右上角握把可实时拖拽重排' : 'Cockpit · Drag any tile grip for live reorder',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: p.muted),
                        ),
                ),
              ),
              const SizedBox(width: 8),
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

        // Hidden tiles restore chips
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

        // Real-Time Animated 12-Column Magnetic Stack
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final layout = _computeLayout(visible, constraints.maxWidth, constraints.maxHeight);
              final needsScroll = layout.totalHeight > constraints.maxHeight + 1.5;

              final stack = SizedBox(
                width: constraints.maxWidth,
                height: layout.totalHeight,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // Render in stable widget.tiles order so Flutter keeps each tile's
                    // AnimatedPositioned State identity intact across live swaps!
                    for (final tile in widget.tiles)
                      if (layout.rects.containsKey(tile.id))
                        _buildAnimatedTile(
                          context,
                          tile,
                          layout.rects[tile.id]!,
                          constraints.maxWidth,
                        ),
                  ],
                ),
              );

              if (needsScroll) {
                return Listener(
                  key: _viewportKey,
                  onPointerMove: _handleAutoScroll,
                  child: SingleChildScrollView(
                    controller: _scrollCtrl,
                    child: stack,
                  ),
                );
              }
              return KeyedSubtree(key: _viewportKey, child: stack);
            },
          ),
        ),
      ],
    );
  }

  Widget _buildAnimatedTile(
    BuildContext context,
    BentoMagnetTile tile,
    Rect rect,
    double viewportWidth,
  ) {
    final p = widget.palette;
    final isDragging = _draggingId == tile.id;
    final radius = BorderRadius.circular(p.isHud ? 7 : 14);

    Widget buildFeedback() => Material(
          color: Colors.transparent,
          elevation: 22,
          shadowColor: p.accent.withValues(alpha: 0.45),
          borderRadius: radius,
          child: Transform.scale(
            scale: 1.02,
            child: SizedBox(
              width: math.min(rect.width, math.max(240.0, viewportWidth * 0.44)),
              height: math.min(rect.height, 180.0),
              child: Container(
                decoration: BoxDecoration(
                  color: p.surface.withValues(alpha: 0.96),
                  borderRadius: radius,
                  border: Border.all(color: p.accent, width: 2.0),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: 0.92,
                          child: tile.builder(context, false),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: p.accent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          widget.isZh ? tile.labelZh : tile.labelEn,
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

    void onDragStart() {
      final snap = _canonicalOrder();
      setState(() {
        _draggingId = tile.id;
        _previewOrder = List<String>.from(snap);
        _orderAtDragStart = List<String>.from(snap);
        _lastSwapTargetId = null;
      });
    }

    // Glowing magnetic landing slot shown in real time via `childWhenDragging` (keeps Draggable mounted!)
    final Widget dropSlot = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      decoration: BoxDecoration(
        color: p.accent.withValues(alpha: p.isLight ? 0.12 : 0.16),
        borderRadius: radius,
        border: Border.all(color: p.accent, width: 2.0),
      ),
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.ads_click_rounded, size: 15, color: p.accent),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                widget.isZh
                    ? '${tile.labelZh} · 松手吸附此处'
                    : '${tile.labelEn} · Drop here',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: p.accent,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final Widget normalCard = Stack(
      children: [
        Positioned.fill(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            decoration: BoxDecoration(
              borderRadius: radius,
              border: widget.editMode
                  ? Border.all(color: p.accent.withValues(alpha: 0.42), width: 1.2)
                  : null,
            ),
            child: tile.builder(context, widget.editMode),
          ),
        ),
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
                dragAnchorStrategy: pointerDragAnchorStrategy,
                feedback: FractionalTranslation(
                  translation: const Offset(-0.5, -0.25),
                  child: buildFeedback(),
                ),
                onDragStarted: onDragStart,
                onDragEnd: (_) => _finishDrag(),
                onDraggableCanceled: (_, __) => _finishDrag(),
                child: Tooltip(
                  message: widget.isZh ? '按住拖拽实时调整磁贴位置' : 'Drag for live reorder',
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: Container(
                      key: ValueKey('grip-${tile.id}'),
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: widget.editMode
                            ? p.accentSoft
                            : p.surfaceAlt.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Icon(
                        Icons.drag_indicator_rounded,
                        size: 13,
                        color: widget.editMode
                            ? p.accent
                            : p.muted.withValues(alpha: 0.72),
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

    // Keep Draggable mounted when dragging via `childWhenDragging` (and in normal grip-drag
    // mode overlay `dropSlot` without unmounting the grip's Draggable!).
    final Widget visualContent = widget.editMode
        ? Draggable<String>(
            data: tile.id,
            dragAnchorStrategy: pointerDragAnchorStrategy,
            feedback: FractionalTranslation(
              translation: const Offset(-0.5, -0.25),
              child: buildFeedback(),
            ),
            childWhenDragging: dropSlot,
            onDragStarted: onDragStart,
            onDragEnd: (_) => _finishDrag(),
            onDraggableCanceled: (_, __) => _finishDrag(),
            child: MouseRegion(cursor: SystemMouseCursors.grab, child: normalCard),
          )
        : Stack(
            children: [
              Positioned.fill(
                child: Opacity(opacity: isDragging ? 0.0 : 1.0, child: normalCard),
              ),
              if (isDragging) Positioned.fill(child: IgnorePointer(child: dropSlot)),
            ],
          );

    final Widget interactiveChild = visualContent;

    return AnimatedPositioned(
      key: ValueKey('pos-${tile.id}'),
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      left: rect.left,
      top: rect.top,
      width: rect.width,
      height: rect.height,
      child: DragTarget<String>(
        key: ValueKey('tile-${tile.id}'),
        onWillAcceptWithDetails: (details) {
          if (details.data != tile.id) {
            _liveMoveTile(details.data, tile.id, details.offset);
            return true;
          }
          return false;
        },
        onMove: (details) {
          if (details.data != tile.id) {
            _liveMoveTile(details.data, tile.id, details.offset);
          }
        },
        onAcceptWithDetails: (details) {
          _liveMoveTile(details.data, tile.id, details.offset);
        },
        builder: (context, _, __) => interactiveChild,
      ),
    );
  }
}
