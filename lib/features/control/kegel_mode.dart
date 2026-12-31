import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/engine/kegel_timer.dart';

/// Опциональный модуль «Таймер Кегеля» (ТЗ 4.5): Сжатие → Удержание →
/// Отдых × N. В фазах сжатия/удержания подаются мягкие команды
/// (40% мощности), в отдыхе — СТОП.
class KegelMode extends StatefulWidget {
  const KegelMode({super.key, required this.onIntensity});

  /// Колбэк уровня интенсивности: u = 0.4 в сжатии/удержании, 0 в отдыхе.
  final void Function(double u) onIntensity;

  @override
  State<KegelMode> createState() => _KegelModeState();
}

class _KegelModeState extends State<KegelMode> {
  final KegelTimer _timer = KegelTimer();
  StreamSubscription<KegelPhaseEvent>? _sub;

  KegelSettings _settings = const KegelSettings();
  KegelPhase _phase = KegelPhase.done;
  int _remainingMs = 0;

  @override
  void initState() {
    super.initState();
    _sub = _timer.events.listen((e) {
      if (!mounted) return;
      setState(() {
        _phase = e.phase;
        _remainingMs = e.remainingMs;
      });
      // Мягкие команды: сжатие и удержание — 40%, отдых/конец — СТОП.
      widget.onIntensity(
        e.phase == KegelPhase.squeeze || e.phase == KegelPhase.hold ? 0.4 : 0.0,
      );
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _timer.dispose();
    super.dispose();
  }

  void _start() => _timer.start(_settings);

  @override
  Widget build(BuildContext context) {
    final running = _timer.isRunning;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cycleMs = _settings.squeezeMs + _settings.holdMs + _settings.restMs;
    final duration = Duration(milliseconds: cycleMs * _settings.repeats);
    final phaseColor = switch (_phase) {
      KegelPhase.squeeze => scheme.onPrimaryContainer,
      KegelPhase.hold => scheme.tertiary,
      KegelPhase.rest || KegelPhase.done => scheme.onSurfaceVariant,
    };
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              children: [
                Text(
                  running ? _phaseLabel(_phase) : 'План тренировки',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: phaseColor,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  running
                      ? '${(_remainingMs / 1000).toStringAsFixed(1)} с'
                      : '${duration.inMinutes}:${duration.inSeconds.remainder(60).toString().padLeft(2, '0')}',
                  style: const TextStyle(
                    fontSize: 40,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -1,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  running
                      ? 'Завершено ${_timer.completedCycles} из ${_settings.repeats}'
                      : _timer.completedCycles > 0
                      ? 'Выполнено повторов · ${_timer.completedCycles}'
                      : 'Повторов · ${_settings.repeats}',
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: running ? scheme.error : scheme.primary,
            foregroundColor: running ? scheme.onError : scheme.onPrimary,
            padding: const EdgeInsets.symmetric(vertical: 16),
          ),
          icon: Icon(running ? Icons.stop_rounded : Icons.play_arrow_rounded),
          label: Text(running ? 'Остановить' : 'Начать тренировку'),
          onPressed: () {
            if (running) {
              _timer.stop();
              widget.onIntensity(0);
              setState(() => _phase = KegelPhase.done);
            } else {
              _start();
            }
          },
        ),
        const SizedBox(height: 20),
        _settingRow(
          'Сжатие · ${(_settings.squeezeMs / 1000).toStringAsFixed(0)} с',
          _settings.squeezeMs / 1000,
          1,
          15,
          (v) => _settings = _settings.copyWith(squeezeMs: (v * 1000).round()),
        ),
        _settingRow(
          'Удержание · ${(_settings.holdMs / 1000).toStringAsFixed(0)} с',
          _settings.holdMs / 1000,
          1,
          15,
          (v) => _settings = _settings.copyWith(holdMs: (v * 1000).round()),
        ),
        _settingRow(
          'Отдых · ${(_settings.restMs / 1000).toStringAsFixed(0)} с',
          _settings.restMs / 1000,
          1,
          30,
          (v) => _settings = _settings.copyWith(restMs: (v * 1000).round()),
        ),
        _settingRow(
          'Повторы · ${_settings.repeats}',
          _settings.repeats.toDouble(),
          1,
          50,
          (v) => _settings = _settings.copyWith(repeats: v.round()),
        ),
      ],
    );
  }

  Widget _settingRow(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      Text(label),
      Slider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        onChanged: (v) => setState(() => onChanged(v)),
      ),
    ],
  );

  String _phaseLabel(KegelPhase phase) => switch (phase) {
    KegelPhase.squeeze => 'Сжатие',
    KegelPhase.hold => 'Удержание',
    KegelPhase.rest => 'Отдых',
    KegelPhase.done => 'Готово',
  };
}

extension on KegelSettings {
  KegelSettings copyWith({
    int? squeezeMs,
    int? holdMs,
    int? restMs,
    int? repeats,
  }) => KegelSettings(
    squeezeMs: squeezeMs ?? this.squeezeMs,
    holdMs: holdMs ?? this.holdMs,
    restMs: restMs ?? this.restMs,
    repeats: repeats ?? this.repeats,
  );
}
