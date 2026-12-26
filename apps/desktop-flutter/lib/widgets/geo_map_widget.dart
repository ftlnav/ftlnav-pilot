import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../models.dart';
import 'sparkline_card.dart';

/// Pure-GPU CustomPainter Global Flow & Live Solar Terminator Map
/// showing real client-local PROXY & DIRECT flows at 120fps with zero web overhead.
class GeoFlowMapWidget extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Container(
              color: palette.isLight ? const Color(0xFFE6EEF8) : const Color(0xFF0A101B),
              child: CustomPaint(
                size: Size.infinite,
                painter: _GeoMapPainter(palette: palette, nodes: nodes, arcs: arcs),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            _legendDot(palette.good, 'PROXY'),
            const SizedBox(width: 12),
            _legendDot(palette.accent, 'DIRECT'),
            const Spacer(),
            Text(
              isZh
                  ? '实时晨昏光照 · 观测 ${nodes.length} 节点 / ${arcs.length} 路径'
                  : 'Live Solar Terminator · ${nodes.length} nodes / ${arcs.length} paths',
              style: TextStyle(fontSize: 11, color: palette.muted),
            ),
          ],
        ),
      ],
    );
  }

  Widget _legendDot(Color c, String text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
          const SizedBox(width: 5),
          Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: palette.muted)),
        ],
      );
}

class _GeoMapPainter extends CustomPainter {
  final PilotPalette palette;
  final List<GeoPoint> nodes;
  final List<GeoMapArc> arcs;

  _GeoMapPainter({required this.palette, required this.nodes, required this.arcs});

  Offset _project(double lat, double lon, Size size) {
    // Pacific-centered projection (150°E center) so Asia <-> North America arcs never split!
    var shifted = lon - 150.0;
    if (shifted < -180.0) shifted += 360.0;
    if (shifted > 180.0) shifted -= 360.0;
    final x = ((shifted + 180.0) / 360.0) * size.width;
    final y = ((90.0 - lat.clamp(-80.0, 80.0)) / 180.0) * size.height;
    return Offset(x, y);
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Subtle lat/lon graticule grid
    final gridPaint = Paint()
      ..color = palette.border.withValues(alpha: 0.35)
      ..strokeWidth = 0.7;
    for (var i = 1; i < 6; i++) {
      final y = size.height * i / 6;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    for (var i = 1; i < 12; i++) {
      final x = size.width * i / 12;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }

    // Live Solar Terminator (night shadow overlay computed from current UTC time)
    final nowUtc = DateTime.now().toUtc();
    final dayOfYear = nowUtc.difference(DateTime.utc(nowUtc.year, 1, 1)).inDays + 1;
    final decl = -23.44 * math.cos(2 * math.pi * (dayOfYear + 10) / 365.0) * math.pi / 180.0;
    final utcHours = nowUtc.hour + nowUtc.minute / 60.0;
    final subSolarLon = (12.0 - utcHours) * 15.0;

    final nightPath = Path();
    const steps = 72;
    for (var i = 0; i <= steps; i++) {
      final x = size.width * i / steps;
      var lon = (i / steps) * 360.0 - 180.0 + 150.0;
      if (lon > 180.0) lon -= 360.0;
      final ha = (lon - subSolarLon) * math.pi / 180.0;
      final termLat = math.atan(-math.cos(ha) / (math.tan(decl).abs() < 0.001 ? 0.001 : math.tan(decl))) * 180.0 / math.pi;
      final y = ((90.0 - termLat.clamp(-85.0, 85.0)) / 180.0) * size.height;
      if (i == 0) {
        nightPath.moveTo(x, y);
      } else {
        nightPath.lineTo(x, y);
      }
    }
    final fillBottom = decl > 0;
    nightPath
      ..lineTo(size.width, fillBottom ? size.height : 0)
      ..lineTo(0, fillBottom ? size.height : 0)
      ..close();
    canvas.drawPath(
      nightPath,
      Paint()..color = (palette.isLight ? const Color(0x201E293B) : const Color(0x45000000)),
    );

    // Draw real flow arcs
    final nodeMap = {for (final n in nodes) n.id: n};
    for (final arc in arcs) {
      final from = nodeMap[arc.fromId];
      final to = nodeMap[arc.toId];
      if (from == null || to == null) continue;
      final p0 = _project(from.lat, from.lon, size);
      final p1 = _project(to.lat, to.lon, size);
      final mid = Offset((p0.dx + p1.dx) / 2, math.min(p0.dy, p1.dy) - 24);
      final arcColor = arc.disposition == 'PROXY' ? palette.good : palette.accent;
      final path = Path()
        ..moveTo(p0.dx, p0.dy)
        ..quadraticBezierTo(mid.dx, mid.dy, p1.dx, p1.dy);
      canvas.drawPath(
        path,
        Paint()
          ..color = arcColor.withValues(alpha: arc.activeConnections > 0 ? 0.9 : 0.45)
          ..strokeWidth = arc.activeConnections > 0 ? 2.2 : 1.3
          ..style = PaintingStyle.stroke,
      );
    }

    // Draw nodes & crisp labels
    for (final n in nodes) {
      final pos = _project(n.lat, n.lon, size);
      final isClient = n.id == 'client-origin';
      final dotColor = isClient ? palette.accent : palette.good;
      canvas.drawCircle(pos, 7, Paint()..color = dotColor.withValues(alpha: 0.24));
      canvas.drawCircle(pos, 3.6, Paint()..color = dotColor);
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
  bool shouldRepaint(covariant _GeoMapPainter old) =>
      old.nodes != nodes || old.arcs != arcs || old.palette != palette;
}
