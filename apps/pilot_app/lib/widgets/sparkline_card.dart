import 'dart:math' as math;
import 'package:flutter/material.dart';

class PilotPalette {
  final Color canvas;
  final Color surface;
  final Color surfaceAlt;
  final Color border;
  final Color accent;
  final Color accentSoft;
  final Color text;
  final Color muted;
  final Color good;
  final Color warn;
  final Color danger;
  final bool isHud;
  final bool isLight;

  const PilotPalette({
    required this.canvas,
    required this.surface,
    required this.surfaceAlt,
    required this.border,
    required this.accent,
    required this.accentSoft,
    required this.text,
    required this.muted,
    required this.good,
    required this.warn,
    required this.danger,
    required this.isHud,
    required this.isLight,
  });

  static PilotPalette resolve(String skin, String themeMode, Brightness platformBrightness) {
    final isHud = skin == 'flight-hud';
    final effectiveMode = themeMode == 'system'
        ? (platformBrightness == Brightness.light ? 'light' : 'dark')
        : themeMode;

    if (isHud) {
      return const PilotPalette(
        canvas: Color(0xFF040910),
        surface: Color(0xFF081420),
        surfaceAlt: Color(0xFF0C1D2E),
        border: Color(0x5822D3EE),
        accent: Color(0xFF22D3EE),
        accentSoft: Color(0x2222D3EE),
        text: Color(0xFFE0F7FF),
        muted: Color(0xFF7CB6CC),
        good: Color(0xFF34D399),
        warn: Color(0xFFFBBF24),
        danger: Color(0xFFF87171),
        isHud: true,
        isLight: false,
      );
    }

    if (effectiveMode == 'light') {
      return const PilotPalette(
        canvas: Color(0xFFF3F6FB),
        surface: Color(0xFFFFFFFF),
        surfaceAlt: Color(0xFFF1F5F9),
        border: Color(0xFFD5DFEC),
        accent: Color(0xFF2563EB),
        accentSoft: Color(0x1E2563EB),
        text: Color(0xFF0F172A),
        muted: Color(0xFF475569),
        good: Color(0xFF10B981),
        warn: Color(0xFFD97706),
        danger: Color(0xFFEF4444),
        isHud: false,
        isLight: true,
      );
    }

    if (effectiveMode == 'oled') {
      return const PilotPalette(
        canvas: Color(0xFF000000),
        surface: Color(0xFF0A0C10),
        surfaceAlt: Color(0xFF12161F),
        border: Color(0xFF1E2532),
        accent: Color(0xFF3B82F6),
        accentSoft: Color(0x263B82F6),
        text: Color(0xFFF1F5F9),
        muted: Color(0xFF94A3B8),
        good: Color(0xFF22C55E),
        warn: Color(0xFFF59E0B),
        danger: Color(0xFFEF4444),
        isHud: false,
        isLight: false,
      );
    }

    return const PilotPalette(
      canvas: Color(0xFF10131A),
      surface: Color(0xFF171B24),
      surfaceAlt: Color(0xFF1F2430),
      border: Color(0xFF293040),
      accent: Color(0xFF3B82F6),
      accentSoft: Color(0x283B82F6),
      text: Color(0xFFE8EEF8),
      muted: Color(0xFF8C98AE),
      good: Color(0xFF22C55E),
      warn: Color(0xFFF59E0B),
      danger: Color(0xFFEF4444),
      isHud: false,
      isLight: false,
    );
  }
}

class BentoCard extends StatelessWidget {
  final PilotPalette palette;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Gradient? gradient;

  const BentoCard({
    super.key,
    required this.palette,
    required this.child,
    this.padding = const EdgeInsets.all(13),
    this.gradient,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(palette.isHud ? 7 : 14);
    Widget box = AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: gradient == null ? palette.surface : null,
        gradient: gradient,
        borderRadius: radius,
        border: Border.all(color: palette.border, width: 1),
        boxShadow: palette.isLight
            ? const [BoxShadow(color: Color(0x0D0F172A), blurRadius: 10, offset: Offset(0, 3))]
            : palette.isHud
                ? [BoxShadow(color: palette.accent.withValues(alpha: 0.08), blurRadius: 16)]
                : null,
      ),
      padding: padding,
      child: child,
    );

    if (palette.isHud) {
      box = CustomPaint(
        foregroundPainter: _HudCornerPainter(palette.accent),
        child: box,
      );
    }
    return box;
  }
}

class _HudCornerPainter extends CustomPainter {
  final Color color;
  _HudCornerPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke;
    const len = 9.0;
    // Top-left bracket
    canvas.drawPath(
      Path()
        ..moveTo(0, len)
        ..lineTo(0, 0)
        ..lineTo(len, 0),
      p,
    );
    // Bottom-right bracket
    canvas.drawPath(
      Path()
        ..moveTo(size.width - len, size.height)
        ..lineTo(size.width, size.height)
        ..lineTo(size.width, size.height - len),
      p,
    );
  }

  @override
  bool shouldRepaint(covariant _HudCornerPainter oldDelegate) => oldDelegate.color != color;
}

class SparklineStatCard extends StatelessWidget {
  final PilotPalette palette;
  final IconData icon;
  final String label;
  final String peakLabel;
  final String valueNum;
  final String valueUnit;
  final String subtext;
  final List<double> points;
  final Color lineColor;

  const SparklineStatCard({
    super.key,
    required this.palette,
    required this.icon,
    required this.label,
    required this.peakLabel,
    required this.valueNum,
    required this.valueUnit,
    required this.subtext,
    required this.points,
    required this.lineColor,
  });

  @override
  Widget build(BuildContext context) {
    return BentoCard(
      palette: palette,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: lineColor),
              const SizedBox(width: 5),
              Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: palette.muted)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  peakLabel,
                  textAlign: TextAlign.right,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.5, color: palette.muted, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ),
              const SizedBox(width: 22),
            ],
          ),
          const SizedBox(height: 5),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  valueNum,
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    height: 1.05,
                    color: palette.isHud ? palette.accent : palette.text,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 5),
                Text(valueUnit, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: palette.muted)),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Text(subtext, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: palette.muted)),
          const SizedBox(height: 4),
          Expanded(
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(10)),
              child: CustomPaint(
                size: Size.infinite,
                painter: _BezierSparkPainter(points: points, color: lineColor),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BezierSparkPainter extends CustomPainter {
  final List<double> points;
  final Color color;

  _BezierSparkPainter({required this.points, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final data = points.length >= 2 ? points : const [0.0, 0.0];
    final maxVal = data.fold<double>(1.0, math.max);
    final stepX = size.width / (data.length - 1);
    final padTop = 6.0;
    final usableH = math.max(4.0, size.height - padTop - 4.0);

    Offset pt(int i) {
      final norm = (data[i] / maxVal).clamp(0.0, 1.0);
      return Offset(i * stepX, size.height - 3.0 - norm * usableH);
    }

    final strokePath = Path();
    final first = pt(0);
    strokePath.moveTo(first.dx, first.dy);
    for (var i = 0; i < data.length - 1; i++) {
      final p0 = pt(i);
      final p1 = pt(i + 1);
      final midX = (p0.dx + p1.dx) / 2;
      strokePath.cubicTo(midX, p0.dy, midX, p1.dy, p1.dx, p1.dy);
    }

    final fillPath = Path.from(strokePath)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color.withValues(alpha: 0.28), color.withValues(alpha: 0.0)],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    final linePaint = Paint()
      ..color = color
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    canvas.drawPath(fillPath, fillPaint);
    canvas.drawPath(strokePath, linePaint);
  }

  @override
  bool shouldRepaint(covariant _BezierSparkPainter old) =>
      old.color != color || old.points != points;
}
