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
    child: CustomPaint(
      painter: _WavePainter(
        levels,
        color,
        Theme.of(context).colorScheme.tertiary,
      ),
    ),
  );
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.levels, this.color, this.endColor);
  final List<double> levels;
  final Color color;
  final Color endColor;
  @override
  void paint(Canvas canvas, Size size) {
    if (levels.isEmpty || size.isEmpty) return;
    final step = size.width / levels.length;
    final pen = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = step * .57
      ..shader = LinearGradient(colors: [color, endColor])
          .createShader(Offset.zero & size);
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
      old.levels != levels || old.color != color || old.endColor != endColor;
}

/// Уровень входного сигнала после обработки, без оценки мощности устройства.
class SignalPanel extends StatelessWidget {
  const SignalPanel({
    super.key,
    required this.icon,
    required this.title,
    required this.level,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final double level;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
        child: Column(
          children: [
            Row(
              children: [
                Icon(icon, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    maxLines: trailing == null ? 2 : null,
                    overflow: trailing == null ? TextOverflow.ellipsis : null,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 10),
            Semantics(
              label: 'Уровень сигнала',
              value: '${(level * 100).round()}%',
              child: CustomPaint(
                size: const Size(double.infinity, 22),
                painter: _MeterPainter(level, scheme),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MeterPainter extends CustomPainter {
  const _MeterPainter(this.level, this.scheme);
  final double level;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    const ticks = 36;
    final step = size.width / ticks;
    final pen = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = (step * .58).clamp(1.0, 6.0);
    final filled = (level * ticks).round();
    for (var i = 0; i < ticks; i++) {
      pen.color = i < filled
          ? Color.lerp(scheme.primary, scheme.tertiary, i / (ticks - 1))!
          : scheme.outlineVariant;
      final x = (i + .5) * step;
      canvas.drawLine(Offset(x, 3), Offset(x, size.height - 3), pen);
    }
  }

  @override
  bool shouldRepaint(_MeterPainter old) =>
      level != old.level || scheme != old.scheme;
}
