import 'dart:math' as math;
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/engine/autopilot.dart';
import 'waveform.dart';

/// Режим «Автопилот» (ТЗ 4.3): процедурный генератор Wave/Pulse/Ramp/Chaos.
/// Пользователь выбирает форму, диапазон мощности (min..max) и темп;
/// движок генерирует u(t) и квантует в команды через колбэк.
class AutopilotMode extends StatefulWidget {
  const AutopilotMode({super.key, required this.onSample});

  /// Колбэк: нормализованный сигнал u(t) ∈ [0, 1] (уже с диапазоном).
  final void Function(double u) onSample;

  @override
  State<AutopilotMode> createState() => _AutopilotModeState();
}

class _AutopilotModeState extends State<AutopilotMode> {
  String _shape = 'wave';
  double _min = 0.1;
  double _max = 0.8;
  double _tempo = 0.5; // циклов в секунду

  bool _running = false;
  Timer? _timer;
  double _variation = .15;
  int _seed = math.Random().nextInt(1 << 30);
  double _sample(int ms) {
    final t = ms / 800;
    double noise(int i) => math.Random(_seed + i).nextDouble() * 2 - 1;
    final delta =
        noise(t.floor()) * (1 - t % 1) + noise(t.floor() + 1) * (t % 1);
    final base = _shape == 'chaos'
        ? math.Random(_seed + ms ~/ 400).nextDouble()
        : shapeByName(_shape).sample(ms, min: 0, max: 1, tempo: _tempo);
    return _min + (_max - _min) * (base + delta * _variation).clamp(0, 1);
  }

  int _tMs = 0;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _toggle() {
    setState(() => _running = !_running);
    if (_running) {
      _tMs = 0;
      _seed = math.Random().nextInt(1 << 30);
      _timer?.cancel();
      // 5 Гц — внутри допустимого диапазона троттлинга (ТЗ 5.4.2).
      _timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
        _tMs += 200;
        widget.onSample(_sample(_tMs));
        if (mounted) setState(() {});
      });
    } else {
      _timer?.cancel();
      _timer = null;
      widget.onSample(0); // СТОП
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _preview(),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: _running ? scheme.error : scheme.primary,
              foregroundColor: _running ? scheme.onError : scheme.onPrimary,
              padding: const EdgeInsets.symmetric(vertical: 16),
            ),
            icon: Icon(_running ? Icons.stop : Icons.play_arrow),
            label: FittedBox(
              child: Text(
                _running ? 'Остановить автопилот' : 'Запустить автопилот',
              ),
            ),
            onPressed: _toggle,
          ),
        ),
        const SizedBox(height: 16),
        _shapeChips(),
        const SizedBox(height: 16),
        _rangeSlider(),
        const SizedBox(height: 8),
        _tempoSlider(),
        Text('Случайность · ${(_variation * 100).round()}%'),
        Slider(
          value: _variation,
          max: .5,
          divisions: 10,
          onChanged: (v) => setState(() => _variation = v),
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _preview() {
    final scheme = Theme.of(context).colorScheme;

    // Sample a separate generator so the preview never changes the output.
    final t = _running ? _tMs : 0;
    final levels = [for (var i = 0; i < 48; i++) _sample(t + i * 80)];
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          colors: [
            scheme.primaryContainer,
            Color.alphaBlend(
              scheme.tertiary.withValues(alpha: .09),
              scheme.surface,
            ),
          ],
        ),
      ),
      child: Waveform(levels: levels, color: scheme.primary),
    );
  }

  Widget _shapeChips() {
    return Wrap(
      spacing: 8,
      runSpacing: 2,
      children: <Widget>[
        _shapeChip('wave', 'Волна'),
        _shapeChip('pulse', 'Пульсация'),
        _shapeChip('ramp', 'Нарастание'),
        _shapeChip('chaos', 'Хаос'),
      ],
    );
  }

  Widget _shapeChip(String id, String label) => ChoiceChip(
    showCheckmark: false,
    avatar: Icon(switch (id) {
      'wave' => Icons.waves_rounded,
      'pulse' => Icons.monitor_heart_outlined,
      'ramp' => Icons.trending_up_rounded,
      _ => Icons.shuffle_rounded,
    }, size: 18),
    label: Text(label),
    selected: _shape == id,
    onSelected: (_) => setState(() {
      _shape = id;
    }),
  );

  Widget _rangeSlider() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('Мощность · ${(_min * 100).round()}% – ${(_max * 100).round()}%'),
        RangeSlider(
          values: RangeValues(_min, _max),
          min: 0,
          max: 1,
          onChanged: (v) => setState(() {
            _min = v.start;
            _max = v.end;
          }),
        ),
      ],
    );
  }

  Widget _tempoSlider() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('Темп · ${_tempo.toStringAsFixed(2)} Гц'),
        Slider(
          value: _tempo,
          min: 0.1,
          max: 3.0,
          onChanged: (v) => setState(() => _tempo = v),
        ),
      ],
    );
  }
}
