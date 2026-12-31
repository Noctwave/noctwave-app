import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Android MySurfaceView uses 60 physical pixels per gear. Scale to the
/// available radius so all ten gears are reachable on narrow screens.
int radialGear(Offset point, Size size) =>
    (1 +
            ((point - size.center(Offset.zero)).distance *
                    20 /
                    size.shortestSide)
                .floor())
        .clamp(1, 10);

class GestureSample {
  const GestureSample(this.tMs, this.point, this.gear, this.xy);
  final int tMs;
  final Offset point;
  final int gear;
  final bool xy;

  double level(int channel) => gear == 0
      ? 0
      : xy
      ? (channel == 0 ? point.dx : 1 - point.dy)
      : gear / 10;
}

class GestureMode extends StatefulWidget {
  const GestureMode({
    super.key,
    required this.dual,
    required this.onSample,
    required this.onStop,
    required this.onSave,
  });
  final bool dual;
  final ValueChanged<GestureSample> onSample;
  final VoidCallback onStop;
  final ValueChanged<List<GestureSample>> onSave;

  @override
  State<GestureMode> createState() => _GestureModeState();
}

class _GestureModeState extends State<GestureMode> {
  final _track = <GestureSample>[];
  final _clock = Stopwatch();
  Timer? _timer;
  int? _pointer;
  bool _live = true, _xy = false;
  double _speed = 1;
  int _index = 0;
  bool get _playing => _timer != null;
  bool get _busy => _playing || _pointer != null;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _sample(PointerEvent e, Size size) {
    if (e.pointer != _pointer || size.isEmpty) return;
    final p = Offset(
      (e.localPosition.dx / size.width).clamp(0, 1),
      (e.localPosition.dy / size.height).clamp(0, 1),
    );
    final s = GestureSample(
      _clock.elapsedMilliseconds,
      p,
      radialGear(e.localPosition, size),
      _xy,
    );
    setState(() {
      if (_track.isNotEmpty && _track.last.tMs == s.tMs) _track.removeLast();
      _track.add(s);
      _index = _track.length - 1;
    });
    if (_live) widget.onSample(s);
    if (_track.length >= 6000) _finish();
  }

  void _finish() {
    if (_pointer == null) return;
    _clock.stop();
    setState(() {
      _pointer = null;
      _track.add(
        GestureSample(
          _clock.elapsedMilliseconds.clamp(_track.last.tMs + 1, 1 << 52),
          _track.last.point,
          0,
          _xy,
        ),
      );
    });
    if (_live) widget.onStop();
  }

  void _toggleLoop() {
    if (_playing) {
      _timer!.cancel();
      setState(() => _timer = null);
      widget.onStop();
      return;
    }
    _clock
      ..reset()
      ..start();
    _index = 0;
    widget.onSample(_track.first);
    final duration = _track.last.tMs;
    setState(() {
      _timer = Timer.periodic(const Duration(milliseconds: 16), (_) {
        final t = (_clock.elapsedMilliseconds * _speed).floor() % duration;
        var next = _index;
        if (_track[next].tMs > t) next = 0;
        while (next + 1 < _track.length - 1 && _track[next + 1].tMs <= t) {
          next++;
        }
        if (next == _index) return;
        setState(() => _index = next);
        widget.onSample(_track[next]);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = scheme.onPrimaryContainer;
    final ready = _pointer == null && _track.length >= 2;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
      child: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) {
                final size = c.biggest;
                return ClipRRect(
                  borderRadius: BorderRadius.circular(26),
                  child: Listener(
                    key: const ValueKey('gesture-pad'),
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (e) {
                      if (_busy || size.isEmpty) return;
                      // An iOS back swipe must never start a motor.
                      if (Theme.of(context).platform == TargetPlatform.iOS &&
                          e.position.dx < 64) {
                        return;
                      }
                      _pointer = e.pointer;
                      _track.clear();
                      _clock
                        ..reset()
                        ..start();
                      _sample(e, size);
                    },
                    onPointerMove: (e) => _sample(e, size),
                    onPointerUp: (e) {
                      if (e.pointer == _pointer) _finish();
                    },
                    onPointerCancel: (e) {
                      if (e.pointer == _pointer) _finish();
                    },
                    child: CustomPaint(
                      size: size,
                      painter: _Trail(
                        _track,
                        _index,
                        color,
                        scheme.tertiary,
                        _xy,
                      ),
                      child: Center(
                        child: _track.isEmpty
                            ? Stack(
                                fit: StackFit.expand,
                                alignment: Alignment.center,
                                children: [
                                  Center(
                                    child: Container(
                                      padding: const EdgeInsets.all(14),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: scheme.surface,
                                        border: Border.all(
                                          color: color.withValues(alpha: .32),
                                        ),
                                      ),
                                      child: Icon(
                                        Icons.touch_app_rounded,
                                        color: color,
                                        size: 32,
                                      ),
                                    ),
                                  ),
                                  if (size.height > 150)
                                    Positioned(
                                      top: size.height / 2 + 40,
                                      left: 8,
                                      right: 8,
                                      child: Text(
                                        _xy
                                            ? 'X и Y · два канала'
                                            : 'От центра к краю',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: scheme.onSurface,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                ],
                              )
                            : null,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Row(
            children: [
              if (widget.dual)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _xy = !_xy;
                          _track.clear();
                        }),
                  child: Text(_xy ? 'XY' : 'Радиус'),
                ),
              Expanded(
                child: Text(
                  _live ? 'Сразу на устройство' : 'Только запись',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              Switch(
                value: _live,
                onChanged: _busy ? null : (v) => setState(() => _live = v),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: ready ? _toggleLoop : null,
                  icon: Icon(_playing ? Icons.stop : Icons.loop),
                  label: FittedBox(child: Text(_playing ? 'Стоп' : 'Повтор')),
                ),
              ),
              const SizedBox(width: 10),
              DropdownButton<double>(
                value: _speed,
                items: [
                  for (final v in const [0.5, 1.0, 1.5, 2.0])
                    DropdownMenuItem(value: v, child: Text('$v×')),
                ],
                onChanged: _busy ? null : (v) => setState(() => _speed = v!),
              ),
              IconButton(
                tooltip: 'Сохранить в ритмы',
                onPressed: ready ? () => widget.onSave(List.of(_track)) : null,
                icon: const Icon(Icons.bookmark_add_outlined),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Trail extends CustomPainter {
  _Trail(this.track, this.index, this.color, this.rose, this.xy);
  final List<GestureSample> track;
  final int index;
  final Color color;
  final Color rose;
  final bool xy;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.18, -.25),
          radius: .85,
          colors: [
            color.withValues(alpha: .22),
            color.withValues(alpha: .075),
            rose.withValues(alpha: .15),
          ],
        ).createShader(rect),
    );
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..color = color.withValues(alpha: .18);
    for (var i = 1; i <= 10; i++) {
      if (xy) {
        canvas.drawLine(
          Offset(size.width * i / 10, 0),
          Offset(size.width * i / 10, size.height),
          line,
        );
        canvas.drawLine(
          Offset(0, size.height * i / 10),
          Offset(size.width, size.height * i / 10),
          line,
        );
      } else {
        canvas.drawCircle(center, size.shortestSide * i / 20, line);
      }
    }
    if (track.isEmpty) return;
    Offset at(int i) => track[i].point.scale(size.width, size.height);
    line.strokeCap = StrokeCap.round;
    for (var i = (index - 52).clamp(1, 6000); i <= index; i++) {
      final f = 1 - (index - i) / 53;
      canvas.drawLine(
        at(i - 1),
        at(i),
        line
          ..strokeWidth = 2 + 9 * f
          ..color = Color.lerp(color, rose, f)!.withValues(alpha: f * f),
      );
    }
    final p = at(index);
    canvas.drawCircle(p, 24, Paint()..color = rose.withValues(alpha: .23));
    canvas.drawCircle(p, 12, Paint()..color = Colors.white);
    canvas.drawCircle(p, 9, Paint()..color = rose);
    if (!xy) {
      for (var i = 0; i < 10; i++) {
        canvas.drawCircle(
          Offset(center.dx + (i - 4.5) * 12, 16),
          3,
          Paint()
            ..color = color.withValues(alpha: i < track[index].gear ? 1 : .18),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Trail oldDelegate) => true;
}
