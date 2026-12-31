import 'package:material_ui/material_ui.dart';

/// Декоративный шёлковый шлейф. Не изображает реальные данные устройства.
class WaveArt extends StatelessWidget {
  const WaveArt({super.key, required this.color, this.heart = false});

  final Color color;
  final bool heart;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: CustomPaint(
      painter: _WavePainter(
        color,
        Theme.of(context).colorScheme.tertiary,
        heart,
      ),
    ),
  );
}

class _WavePainter extends CustomPainter {
  const _WavePainter(this.color, this.rose, this.heart);
  final Color color;
  final Color rose;
  final bool heart;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    if (size.isEmpty) return;
    canvas.clipRect(Offset.zero & size);
    final lilac = Color.lerp(color, const Color(0xFFC19AFF), .56)!;
    final paint = Paint()..style = PaintingStyle.stroke;
    for (var i = 0; i <= 21; i++) {
      final t = i / 21;
      final path = Path()
        ..moveTo(-.08 * w, h * (.42 + .37 * t))
        ..cubicTo(
          .26 * w,
          h * (.02 + .14 * t),
          .26 * w,
          h * (1.08 - .3 * t),
          .62 * w,
          h * (.58 - .18 * t),
        )
        ..cubicTo(
          .82 * w,
          h * (.28 - .43 * t),
          .91 * w,
          h * (.17 + .47 * t),
          1.1 * w,
          h * (.32 + .23 * t),
        );
      canvas.drawPath(
        path,
        paint
          ..strokeWidth = i == 0 || i == 21 ? 1.4 : .8
          ..shader = LinearGradient(
            colors: [
              color.withValues(alpha: .14),
              lilac.withValues(alpha: .55 - .34 * t),
              rose.withValues(alpha: .22 + .32 * t),
              rose.withValues(alpha: .08),
            ],
          ).createShader(Offset.zero & size),
      );
    }
    if (heart) {
      final d = size.shortestSide * .78;
      canvas.save();
      canvas.translate(w * .5, h * .49);
      canvas.rotate(-.16);
      canvas.scale(d);
      final path = Path()
        ..moveTo(0, .39)
        ..cubicTo(-.07, .34, -.46, .10, -.46, -.15)
        ..cubicTo(-.46, -.42, -.14, -.47, 0, -.26)
        ..cubicTo(.14, -.47, .46, -.42, .46, -.15)
        ..cubicTo(.46, .10, .07, .34, 0, .39)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(.45, -.58),
            radius: 1.14,
            colors: [
              const Color(0xFFFFDFEF),
              const Color(0xFFFF89B6),
              lilac,
              color,
            ],
          ).createShader(path.getBounds()),
      );
      canvas.drawPath(
        Path()
          ..moveTo(-.37, -.15)
          ..quadraticBezierTo(-.35, -.3, -.21, -.29),
        Paint()
          ..color = const Color(0x99FFFFFF)
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = .036,
      );
      canvas.restore();
    }
    for (final (x, y, radius) in const [
      (.17, .18, 7.0),
      (.84, .72, 9.0),
      (.76, .11, 4.0),
      (.23, .84, 3.0),
    ]) {
      canvas.save();
      canvas.translate(x * w, y * h);
      canvas.scale(radius);
      final star = Path()
        ..moveTo(0, -1)
        ..quadraticBezierTo(.08, -.08, .82, 0)
        ..quadraticBezierTo(.08, .08, 0, 1)
        ..quadraticBezierTo(-.08, .08, -.82, 0)
        ..quadraticBezierTo(-.08, -.08, 0, -1);
      canvas.drawPath(star, Paint()..color = x > .5 ? rose : lilac);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      color != old.color || rose != old.rose || heart != old.heart;
}
