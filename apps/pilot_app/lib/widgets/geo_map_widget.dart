import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../models.dart';
import 'sparkline_card.dart';

/// Pure-GPU 2D & 3D Globe Flow Map with live solar day/night terminator,
/// offline Natural-Earth simplified landmasses, bounded 2D zoom, interactive
/// 3D globe rotation, and node local-time tooltips (zero network requests).
class GeoFlowMapWidget extends StatefulWidget {
  final PilotPalette palette;
  final List<GeoPoint> nodes;
  final List<GeoMapArc> arcs;
  final bool isZh;

  const GeoFlowMapWidget({
    super.key,
    required this.palette,
    required this.nodes,
    required this.arcs,
    required this.isZh,
  });

  @override
  State<GeoFlowMapWidget> createState() => _GeoFlowMapWidgetState();
}

class _GeoFlowMapWidgetState extends State<GeoFlowMapWidget> {
  bool _is3d = false;
  double _zoom = 1.0; // Bounded 1.0x..2.8x on 2D
  double _globeLon = 125.0; // Pacific/Asia-centered default
  double _globeLat = 20.0;
  GeoPoint? _selectedNode;

  String _formatLocalTime(double lon) {
    final offsetHours = (lon / 15.0).round().clamp(-12, 14);
    final local = DateTime.now().toUtc().add(Duration(hours: offsetHours));
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final sign = offsetHours >= 0 ? '+' : '';
    return '$hh:$mm (UTC$sign$offsetHours)';
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final isZh = widget.isZh;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Container(
              color: p.isLight ? const Color(0xFFE6EEF8) : const Color(0xFF070D17),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: LayoutBuilder(
                      builder: (ctx, box) {
                        final size = Size(box.maxWidth, box.maxHeight);
                        return GestureDetector(
                          onPanUpdate: _is3d
                              ? (d) => setState(() {
                                    _globeLon = (_globeLon - d.delta.dx * 0.45) % 360.0;
                                    _globeLat = (_globeLat + d.delta.dy * 0.35).clamp(-65.0, 65.0);
                                  })
                              : null,
                          onTapUp: (details) {
                            final hit = _hitTestNode(details.localPosition, size);
                            setState(() => _selectedNode = hit);
                          },
                          child: _is3d
                              ? CustomPaint(
                                  size: size,
                                  painter: _Globe3dPainter(
                                    palette: p,
                                    nodes: widget.nodes,
                                    arcs: widget.arcs,
                                    centerLon: _globeLon,
                                    centerLat: _globeLat,
                                    selectedId: _selectedNode?.id,
                                  ),
                                )
                              : InteractiveViewer(
                                  minScale: 1.0,
                                  maxScale: 2.8,
                                  panEnabled: _zoom > 1.01,
                                  child: Transform.scale(
                                    scale: _zoom,
                                    child: CustomPaint(
                                      size: size,
                                      painter: _GeoMap2dPainter(
                                        palette: p,
                                        nodes: widget.nodes,
                                        arcs: widget.arcs,
                                        selectedId: _selectedNode?.id,
                                      ),
                                    ),
                                  ),
                                ),
                        );
                      },
                    ),
                  ),
                  // Top-right compact 2D/3D + bounded zoom controls
                  Positioned(
                    top: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                      decoration: BoxDecoration(
                        color: p.surface.withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: p.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _miniBtn(p, '2D', !_is3d, () => setState(() => _is3d = false)),
                          const SizedBox(width: 2),
                          _miniBtn(p, '3D', _is3d, () => setState(() => _is3d = true)),
                          if (!_is3d) ...[
                            const SizedBox(width: 4),
                            _miniBtn(p, '−', false, () => setState(() => _zoom = (_zoom - 0.35).clamp(1.0, 2.8))),
                            const SizedBox(width: 2),
                            _miniBtn(p, '+', false, () => setState(() => _zoom = (_zoom + 0.35).clamp(1.0, 2.8))),
                          ],
                        ],
                      ),
                    ),
                  ),
                  // Node info + Local Time HUD Tooltip
                  if (_selectedNode != null)
                    Positioned(
                      left: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: p.surface.withValues(alpha: 0.94),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: p.accent.withValues(alpha: 0.7)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.schedule_rounded, size: 13, color: p.accent),
                            const SizedBox(width: 6),
                            Text(
                              '${_selectedNode!.city.isNotEmpty ? _selectedNode!.city : _selectedNode!.label} · ${_formatLocalTime(_selectedNode!.lon)}',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.text),
                            ),
                            const SizedBox(width: 6),
                            GestureDetector(
                              onTap: () => setState(() => _selectedNode = null),
                              child: Icon(Icons.close_rounded, size: 13, color: p.muted),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            _legendDot(p.good, 'PROXY'),
            const SizedBox(width: 12),
            _legendDot(p.accent, 'DIRECT'),
            const Spacer(),
            Flexible(
              child: Text(
                isZh
                    ? '${_is3d ? '3D 实时光照（可拖拽旋转）' : '2D 实时晨昏线'} · ${widget.nodes.length} 节点 / ${widget.arcs.length} 路径'
                    : '${_is3d ? '3D Live Solar (Drag)' : '2D Solar Terminator'} · ${widget.nodes.length} nodes / ${widget.arcs.length} paths',
                style: TextStyle(fontSize: 11, color: p.muted),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ],
    );
  }

  GeoPoint? _hitTestNode(Offset tap, Size size) {
    GeoPoint? best;
    double bestDist = 22.0;
    for (final n in widget.nodes) {
      final pos = _is3d
          ? _projectOrtho(n.lat, n.lon, size, _globeLon, _globeLat)
          : _project2d(n.lat, n.lon, size);
      if (pos == null) continue;
      final d = (pos - tap).distance;
      if (d < bestDist) {
        bestDist = d;
        best = n;
      }
    }
    return best;
  }

  Widget _miniBtn(PilotPalette p, String label, bool active, VoidCallback onTap) => InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: active ? p.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: active ? p.accent : p.muted,
            ),
          ),
        ),
      );

  Widget _legendDot(Color c, String text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
          const SizedBox(width: 5),
          Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: widget.palette.muted)),
        ],
      );
}

// Offline simplified continent polygons (lat, lon) — zero external requests.
const List<List<(double, double)>> _continents = [
  // North America
  [(70, -162), (60, -140), (49, -125), (32, -117), (18, -104), (8, -82), (21, -87), (26, -80), (45, -60), (60, -64), (70, -95)],
  // South America
  [(11, -74), (5, -52), (-6, -35), (-23, -43), (-54, -68), (-42, -74), (-18, -71), (1, -80)],
  // Eurasia
  [(36, -9), (44, -9), (51, 2), (60, 5), (70, 28), (68, 60), (72, 105), (66, 170), (52, 140), (35, 130), (22, 114), (10, 106), (22, 90), (8, 77), (25, 62), (13, 44), (31, 34), (37, 27), (41, 14)],
  // Africa
  [(36, -6), (31, 32), (12, 44), (11, 51), (-15, 40), (-34, 18), (-18, 12), (5, 9), (5, -8), (15, -17)],
  // Australia
  [(-12, 130), (-11, 142), (-28, 153), (-38, 145), (-35, 117), (-22, 114)],
  // Japan / Taiwan / UK accents
  [(43, 145), (35, 140), (31, 131), (36, 136)],
];

Offset _project2d(double lat, double lon, Size size) {
  var shifted = lon - 150.0;
  if (shifted < -180.0) shifted += 360.0;
  if (shifted > 180.0) shifted -= 360.0;
  final x = ((shifted + 180.0) / 360.0) * size.width;
  final y = ((90.0 - lat.clamp(-80.0, 80.0)) / 180.0) * size.height;
  return Offset(x, y);
}

Offset? _projectOrtho(double lat, double lon, Size size, double cLon, double cLat) {
  final phi = lat * math.pi / 180.0;
  final lam = lon * math.pi / 180.0;
  final phi0 = cLat * math.pi / 180.0;
  final lam0 = cLon * math.pi / 180.0;
  final cosC = math.sin(phi0) * math.sin(phi) + math.cos(phi0) * math.cos(phi) * math.cos(lam - lam0);
  if (cosC < 0) return null; // Far hemisphere
  final r = math.min(size.width, size.height) * 0.43;
  final cx = size.width / 2;
  final cy = size.height / 2;
  final x = cx + r * math.cos(phi) * math.sin(lam - lam0);
  final y = cy - r * (math.cos(phi0) * math.sin(phi) - math.sin(phi0) * math.cos(phi) * math.cos(lam - lam0));
  return Offset(x, y);
}

({double declRad, double subSolarLon}) _solarPosition() {
  final nowUtc = DateTime.now().toUtc();
  final dayOfYear = nowUtc.difference(DateTime.utc(nowUtc.year, 1, 1)).inDays + 1;
  final decl = -23.44 * math.cos(2 * math.pi * (dayOfYear + 10) / 365.0) * math.pi / 180.0;
  final utcHours = nowUtc.hour + nowUtc.minute / 60.0;
  final subSolarLon = (12.0 - utcHours) * 15.0;
  return (declRad: decl, subSolarLon: subSolarLon);
}

class _GeoMap2dPainter extends CustomPainter {
  final PilotPalette palette;
  final List<GeoPoint> nodes;
  final List<GeoMapArc> arcs;
  final String? selectedId;

  _GeoMap2dPainter({required this.palette, required this.nodes, required this.arcs, this.selectedId});

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = palette.border.withValues(alpha: 0.30)
      ..strokeWidth = 0.6;
    for (var i = 1; i < 6; i++) {
      canvas.drawLine(Offset(0, size.height * i / 6), Offset(size.width, size.height * i / 6), gridPaint);
    }
    for (var i = 1; i < 12; i++) {
      canvas.drawLine(Offset(size.width * i / 12, 0), Offset(size.width * i / 12, size.height), gridPaint);
    }

    // Simplified offline continents
    final landFill = Paint()
      ..color = palette.isLight ? const Color(0xFFCBD9EC) : const Color(0xFF152236)
      ..style = PaintingStyle.fill;
    final landStroke = Paint()
      ..color = palette.border.withValues(alpha: 0.55)
      ..strokeWidth = 0.8
      ..style = PaintingStyle.stroke;
    for (final poly in _continents) {
      final path = Path();
      for (var i = 0; i < poly.length; i++) {
        final pt = _project2d(poly[i].$1, poly[i].$2, size);
        if (i == 0) {
          path.moveTo(pt.dx, pt.dy);
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
      }
      path.close();
      canvas.drawPath(path, landFill);
      canvas.drawPath(path, landStroke);
    }

    // Live solar terminator
    final sun = _solarPosition();
    final nightPath = Path();
    const steps = 72;
    for (var i = 0; i <= steps; i++) {
      final x = size.width * i / steps;
      var lon = (i / steps) * 360.0 - 180.0 + 150.0;
      if (lon > 180.0) lon -= 360.0;
      final ha = (lon - sun.subSolarLon) * math.pi / 180.0;
      final tanD = math.tan(sun.declRad);
      final termLat = math.atan(-math.cos(ha) / (tanD.abs() < 0.001 ? 0.001 : tanD)) * 180.0 / math.pi;
      final y = ((90.0 - termLat.clamp(-85.0, 85.0)) / 180.0) * size.height;
      if (i == 0) {
        nightPath.moveTo(x, y);
      } else {
        nightPath.lineTo(x, y);
      }
    }
    final fillBottom = sun.declRad > 0;
    nightPath
      ..lineTo(size.width, fillBottom ? size.height : 0)
      ..lineTo(0, fillBottom ? size.height : 0)
      ..close();
    canvas.drawPath(
      nightPath,
      Paint()..color = (palette.isLight ? const Color(0x221E293B) : const Color(0x52000000)),
    );

    final nodeMap = {for (final n in nodes) n.id: n};
    for (final arc in arcs) {
      final from = nodeMap[arc.fromId];
      final to = nodeMap[arc.toId];
      if (from == null || to == null) continue;
      final p0 = _project2d(from.lat, from.lon, size);
      final p1 = _project2d(to.lat, to.lon, size);
      final mid = Offset((p0.dx + p1.dx) / 2, math.min(p0.dy, p1.dy) - 24);
      final arcColor = arc.disposition == 'PROXY' ? palette.good : palette.accent;
      final path = Path()
        ..moveTo(p0.dx, p0.dy)
        ..quadraticBezierTo(mid.dx, mid.dy, p1.dx, p1.dy);
      canvas.drawPath(
        path,
        Paint()
          ..color = arcColor.withValues(alpha: arc.activeConnections > 0 ? 0.92 : 0.45)
          ..strokeWidth = arc.activeConnections > 0 ? 2.1 : 1.3
          ..style = PaintingStyle.stroke,
      );
    }

    for (final n in nodes) {
      final pos = _project2d(n.lat, n.lon, size);
      final isClient = n.id == 'client-origin';
      final isSel = n.id == selectedId;
      final dotColor = isClient ? palette.accent : palette.good;
      canvas.drawCircle(pos, isSel ? 9 : 6.5, Paint()..color = dotColor.withValues(alpha: 0.28));
      canvas.drawCircle(pos, isSel ? 4.5 : 3.5, Paint()..color = dotColor);
      final tp = TextPainter(
        text: TextSpan(
          text: n.city.isNotEmpty ? n.city : n.label,
          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: palette.text),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset((pos.dx + 6).clamp(4, size.width - tp.width - 4), (pos.dy - 6).clamp(4, size.height - 14)));
    }
  }

  @override
  bool shouldRepaint(covariant _GeoMap2dPainter old) =>
      old.nodes != nodes || old.arcs != arcs || old.palette != palette || old.selectedId != selectedId;
}

class _Globe3dPainter extends CustomPainter {
  final PilotPalette palette;
  final List<GeoPoint> nodes;
  final List<GeoMapArc> arcs;
  final double centerLon;
  final double centerLat;
  final String? selectedId;

  _Globe3dPainter({
    required this.palette,
    required this.nodes,
    required this.arcs,
    required this.centerLon,
    required this.centerLat,
    this.selectedId,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.min(size.width, size.height) * 0.43;
    final center = Offset(size.width / 2, size.height / 2);

    // Atmosphere glow + Ocean sphere
    canvas.drawCircle(
      center,
      r + 5,
      Paint()..color = palette.accent.withValues(alpha: 0.14),
    );
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.35),
          colors: palette.isLight
              ? const [Color(0xFFDBEAFE), Color(0xFF93C5FD)]
              : const [Color(0xFF14243B), Color(0xFF070E1A)],
        ).createShader(Rect.fromCircle(center: center, radius: r)),
    );

    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: center, radius: r)));

    // Lat/lon wireframes
    final wire = Paint()
      ..color = palette.border.withValues(alpha: 0.35)
      ..strokeWidth = 0.65
      ..style = PaintingStyle.stroke;
    for (double lat = -60; lat <= 60; lat += 30) {
      final path = Path();
      var started = false;
      for (double lon = -180; lon <= 180; lon += 6) {
        final pt = _projectOrtho(lat, lon, size, centerLon, centerLat);
        if (pt == null) {
          started = false;
          continue;
        }
        if (!started) {
          path.moveTo(pt.dx, pt.dy);
          started = true;
        } else {
          path.lineTo(pt.dx, pt.dy);
        }
      }
      canvas.drawPath(path, wire);
    }

    // Continents on front hemisphere
    final landFill = Paint()
      ..color = palette.isLight ? const Color(0xFFBFD4EB) : const Color(0xFF1A2D46)
      ..style = PaintingStyle.fill;
    for (final poly in _continents) {
      final pts = <Offset>[];
      for (final p in poly) {
        final pr = _projectOrtho(p.$1, p.$2, size, centerLon, centerLat);
        if (pr != null) pts.add(pr);
      }
      if (pts.length >= 3) {
        final path = Path()..moveTo(pts.first.dx, pts.first.dy);
        for (var i = 1; i < pts.length; i++) {
          path.lineTo(pts[i].dx, pts[i].dy);
        }
        path.close();
        canvas.drawPath(path, landFill);
      }
    }

    // Solar day/night hemisphere shading
    final sun = _solarPosition();
    final sunDelta = (sun.subSolarLon - centerLon) * math.pi / 180.0;
    final lightAlign = Alignment(math.sin(sunDelta).clamp(-0.9, 0.9), -math.sin(sun.declRad).clamp(-0.6, 0.6));
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..shader = RadialGradient(
          center: lightAlign,
          radius: 1.15,
          colors: [
            Colors.transparent,
            (palette.isLight ? const Color(0x280F172A) : const Color(0x88000000)),
          ],
          stops: const [0.48, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: r)),
    );

    // 3D Arcs & Nodes
    final nodeMap = {for (final n in nodes) n.id: n};
    for (final arc in arcs) {
      final from = nodeMap[arc.fromId];
      final to = nodeMap[arc.toId];
      if (from == null || to == null) continue;
      final p0 = _projectOrtho(from.lat, from.lon, size, centerLon, centerLat);
      final p1 = _projectOrtho(to.lat, to.lon, size, centerLon, centerLat);
      if (p0 == null || p1 == null) continue;
      final mid = Offset((p0.dx + p1.dx) / 2, (p0.dy + p1.dy) / 2 - 22);
      final arcColor = arc.disposition == 'PROXY' ? palette.good : palette.accent;
      canvas.drawPath(
        Path()
          ..moveTo(p0.dx, p0.dy)
          ..quadraticBezierTo(mid.dx, mid.dy, p1.dx, p1.dy),
        Paint()
          ..color = arcColor.withValues(alpha: 0.9)
          ..strokeWidth = 2.0
          ..style = PaintingStyle.stroke,
      );
    }

    for (final n in nodes) {
      final pos = _projectOrtho(n.lat, n.lon, size, centerLon, centerLat);
      if (pos == null) continue;
      final isClient = n.id == 'client-origin';
      final dotColor = isClient ? palette.accent : palette.good;
      canvas.drawCircle(pos, n.id == selectedId ? 8 : 5.5, Paint()..color = dotColor.withValues(alpha: 0.3));
      canvas.drawCircle(pos, 3.4, Paint()..color = dotColor);
    }

    canvas.restore();
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..color = palette.accent.withValues(alpha: 0.45)
        ..strokeWidth = 1.1
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _Globe3dPainter old) =>
      old.centerLon != centerLon ||
      old.centerLat != centerLat ||
      old.nodes != nodes ||
      old.arcs != arcs ||
      old.palette != palette ||
      old.selectedId != selectedId;
}
