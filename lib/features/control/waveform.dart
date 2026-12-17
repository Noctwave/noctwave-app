import 'package:material_ui/material_ui.dart';

/// A small preview of sampled levels. The current sample is on the left.
class Waveform extends StatelessWidget {
  const Waveform({
    super.key,
    required this.levels,
    required this.color,
    this.height = 64,
  });
  final List<double> levels;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    height: height,
    child: CustomPaint(painter: _WavePainter(levels, color)),
  );
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.levels, this.color);
  final List<double> levels;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    if (levels.isEmpty || size.isEmpty) return;
    final step = size.width / levels.length;
    final pen = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = step * .57
      ..shader = LinearGradient(
        colors: [color, Color.lerp(color, const Color(0xffff698f), .55)!],
      ).createShader(Offset.zero & size);
    for (final (i, level) in levels.indexed) {
      final x = step * (i + .5);
      final h = (.05 + .39 * level.clamp(0, 1)) * size.height;
      canvas.drawLine(
        Offset(x, size.height / 2 - h),
        Offset(x, size.height / 2 + h),
        pen,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.levels != levels || old.color != color;
}
