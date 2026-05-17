import 'package:flutter/material.dart';

const bookmarkColors = [
  Color(0xFF3DAA5C), // sage
  Color(0xFFD4541E), // terracotta
  Color(0xFFE8A820), // amber
  Color(0xFFCC4488), // rose
  Color(0xFF5B52C8), // indigo
];

/// Paints a single bookmark slot as a backlit LED / indicator lamp.
///
/// [isLit] true  → white-hot core radiating to vivid color (lamp on)
/// [isLit] false → color visible at ~40% brightness (lamp half-lit / off)
class LedSlotPainter extends CustomPainter {
  final Color color;
  final bool isLit;

  const LedSlotPainter({required this.color, required this.isLit});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rRect = RRect.fromRectAndRadius(rect, const Radius.circular(8));

    canvas.clipRRect(rRect);

    // Black base
    canvas.drawRect(rect, Paint()..color = Colors.black);

    if (isLit) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            center: Alignment.center,
            radius: 0.9,
            colors: [
              Colors.white,
              color,
              Color.lerp(color, Colors.black, 0.5)!,
            ],
            stops: const [0.0, 0.26, 1.0],
          ).createShader(rect),
      );
    } else {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            center: Alignment.center,
            radius: 0.9,
            colors: [
              color.withValues(alpha: 0.55),
              color.withValues(alpha: 0.28),
              Colors.black,
            ],
            stops: const [0.0, 0.55, 1.0],
          ).createShader(rect),
      );
    }

    // Specular dome highlight
    final specCenter = Offset(size.width * 0.5, size.height * 0.22);
    final specRect = Rect.fromCenter(
        center: specCenter, width: size.width * 0.55, height: size.height * 0.4);
    canvas.drawOval(
      specRect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: isLit ? 0.72 : 0.22),
            Colors.white.withValues(alpha: 0.0),
          ],
        ).createShader(specRect),
    );

    // Rim
    canvas.drawRRect(
      rRect.deflate(0.5),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.1)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(LedSlotPainter old) =>
      old.color != color || old.isLit != isLit;
}
