import 'package:flutter/material.dart';

/// Crisp Editorial Fintech Smart-Track-AI brand mark matching the Android launcher icon.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _BrandLogoPainter(),
      ),
    );
  }
}

class _BrandLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(s * 0.25),
    );

    final bgPaint = Paint()..color = const Color(0xFF2B4C7E);
    canvas.drawRRect(rrect, bgPaint);

    final baselinePaint = Paint()
      ..color = const Color(0xFF5B8DEF)
      ..strokeWidth = s * 0.065
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawLine(
      Offset(s * 0.24, s * 0.74),
      Offset(s * 0.76, s * 0.74),
      baselinePaint,
    );

    final linePaint = Paint()
      ..color = const Color(0xFFF7F6F2)
      ..strokeWidth = s * 0.085
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final path = Path()
      ..moveTo(s * 0.25, s * 0.62)
      ..lineTo(s * 0.43, s * 0.43)
      ..lineTo(s * 0.56, s * 0.53)
      ..lineTo(s * 0.74, s * 0.29);
    canvas.drawPath(path, linePaint);

    final dotPaint = Paint()..color = const Color(0xFF22C58B);
    canvas.drawCircle(Offset(s * 0.74, s * 0.29), s * 0.075, dotPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
