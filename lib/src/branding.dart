import 'package:material_ui/material_ui.dart';

/// Original Yasomi Y/discovery-spark mark; matching SVG is in assets/.
class YasomiMark extends StatelessWidget {
  const YasomiMark({super.key, this.size = 40});
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Yasomi',
    child: CustomPaint(size: Size.square(size), painter: const _MarkPainter()),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 192, size.height / 192);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(4, 4, 184, 184),
        const Radius.circular(48),
      ),
      Paint()..color = const Color(0xFF18141F),
    );
    final y = Path()
      ..moveTo(50, 52)
      ..lineTo(96, 98)
      ..lineTo(142, 52)
      ..moveTo(96, 98)
      ..lineTo(96, 148);
    canvas.drawPath(
      y,
      Paint()
        ..color = const Color(0xFF8B5CF6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 20
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    final spark = Path()
      ..moveTo(142, 96)
      ..lineTo(147, 109)
      ..lineTo(160, 114)
      ..lineTo(147, 119)
      ..lineTo(142, 132)
      ..lineTo(137, 119)
      ..lineTo(124, 114)
      ..lineTo(137, 109)
      ..close();
    canvas.drawPath(spark, Paint()..color = const Color(0xFFC084FC));
    canvas.drawCircle(
      const Offset(50, 52),
      10,
      Paint()..color = const Color(0xFFA78BFA),
    );
  }

  @override
  bool shouldRepaint(covariant _MarkPainter oldDelegate) => false;
}
