import 'package:material_ui/material_ui.dart';

import '../../core/engine/pattern_engine.dart';
import '../../core/models/device_profile.dart';
import '../../core/storage/local_store.dart';
import '../../core/theme/noctwave_sheet.dart';
import '../../core/theme/wave_art.dart';

/// Режим «Ритмы» (ТЗ 4.3): библиотека локально сохранённых паттернов,
/// воспроизведение с Loop и скоростью 0.5x–2.0x, переименование/удаление.
class RhythmsMode extends StatefulWidget {
  const RhythmsMode({
    super.key,
    required this.device,
    required this.store,
    required this.onCommand,
    required this.onStop,
  });

  final VoidCallback onStop;
  final DeviceProfile device;
  final LocalStore store;
  final void Function(String channelId, String cmdHex) onCommand;

  @override
  State<RhythmsMode> createState() => _RhythmsModeState();
}

class _RhythmsModeState extends State<RhythmsMode> {
  late PatternPlayer _player;
  List<RecordedPattern> _patterns = <RecordedPattern>[];
  String? _playingId;
  bool _loop = true;
  double _speed = 1.0;
  static final _speeds = {0.5: '0,5×', 1.0: '1×', 1.5: '1,5×', 2.0: '2×'};

  @override
  void initState() {
    super.initState();
    _player = PatternPlayer(
      onCommand: widget.onCommand,
      onComplete: _endPlayback,
    );
    _reload();
  }

  @override
  void dispose() {
    _player.stop();
    super.dispose();
  }

  void _reload() {
    setState(() {
      _patterns = widget.store
          .loadPatterns()
          .where((p) => p.deviceId == widget.device.id)
          .toList();
    });
  }

  void _endPlayback() {
    _player.stop();
    widget.onStop();
    setState(() => _playingId = null);
  }

  void _togglePlay(RecordedPattern pattern) {
    if (_playingId == pattern.id) {
      _endPlayback();
      return;
    }
    _player.play(pattern, speed: _speed, loop: _loop);
    setState(() => _playingId = pattern.id);
  }

  Future<void> _chooseSpeed() async {
    final speed = await showNoctwaveSheet<double>(
      context,
      title: 'Скорость воспроизведения',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final option in _speeds.entries)
            WaveAction(
              icon: Icons.speed_rounded,
              title: option.value,
              highlight: option.key == _speed,
              trailing: option.key == _speed
                  ? const Icon(Icons.check_rounded, semanticLabel: 'Выбрано')
                  : const SizedBox.shrink(),
              onTap: () => Navigator.pop(ctx, option.key),
            ),
        ],
      ),
    );
    if (mounted && speed != null) setState(() => _speed = speed);
  }

  Future<void> _showPatternMenu(RecordedPattern pattern) async {
    final action = await showNoctwaveSheet<String>(
      context,
      title: pattern.name,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WaveAction(
            icon: Icons.drive_file_rename_outline_rounded,
            title: 'Переименовать',
            onTap: () => Navigator.pop(ctx, 'rename'),
          ),
          WaveAction(
            icon: Icons.delete_outline_rounded,
            title: 'Удалить',
            destructive: true,
            onTap: () => Navigator.pop(ctx, 'delete'),
          ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'delete') return _delete(pattern);
    final name = await showNameSheet(
      context,
      title: 'Переименовать ритм',
      initialValue: pattern.name,
    );
    if (!mounted || name == null || name.isEmpty) return;
    final all = widget.store.loadPatterns();
    final idx = all.indexWhere((p) => p.id == pattern.id);
    if (idx < 0) return;
    final json = all[idx].toJson()..['name'] = name;
    all[idx] = RecordedPattern.fromJson(json);
    await widget.store.savePatterns(all);
    if (mounted) _reload();
  }

  Future<void> _delete(RecordedPattern pattern) async {
    if (_playingId == pattern.id) {
      _endPlayback();
    }
    final all = widget.store
        .loadPatterns()
        .where((p) => p.id != pattern.id)
        .toList();
    await widget.store.savePatterns(all);
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (_patterns.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Column(
            children: [
              SizedBox(
                height: 110,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(child: WaveArt(color: scheme.primary)),
                    CircleAvatar(
                      radius: 32,
                      backgroundColor: scheme.primaryContainer,
                      foregroundColor: scheme.onPrimaryContainer,
                      child: const Icon(Icons.graphic_eq_rounded, size: 32),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text('Твои ритмы', style: theme.textTheme.titleLarge),
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 8, 28, 0),
                child: Text(
                  'Нажми REC и поиграй с пультом. Нажми ещё раз, чтобы сохранить ритм. Сюда же можно добавить жест.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              FilterChip(
                avatar: const Icon(Icons.repeat_rounded, size: 18),
                showCheckmark: false,
                label: const Text('Повтор'),
                selected: _loop,
                onSelected: (v) => setState(() => _loop = v),
              ),
              TextButton.icon(
                onPressed: _chooseSpeed,
                icon: const Icon(
                  Icons.speed_rounded,
                  semanticLabel: 'Скорость',
                ),
                label: Text(_speeds[_speed]!),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: _patterns.length,
            separatorBuilder: (context, index) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              final p = _patterns[i];
              final playing = _playingId == p.id;
              return Card(
                margin: EdgeInsets.zero,
                color: playing ? scheme.primaryContainer : scheme.surface,
                child: ListTile(
                  contentPadding: const EdgeInsets.only(left: 14, right: 4),
                  leading: CircleAvatar(
                    backgroundColor: playing
                        ? scheme.primary
                        : scheme.primaryContainer,
                    foregroundColor: playing
                        ? scheme.onPrimary
                        : scheme.onPrimaryContainer,
                    child: Icon(
                      playing ? Icons.stop_rounded : Icons.play_arrow_rounded,
                      semanticLabel: playing ? 'Остановить' : 'Воспроизвести',
                    ),
                  ),
                  title: Text(
                    p.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${(p.durationMs / 1000).toStringAsFixed(1)} с · команд ${p.events.length}',
                  ),
                  onTap: () => _togglePlay(p),
                  trailing: IconButton(
                    tooltip: 'Меню ритма',
                    icon: const Icon(Icons.more_horiz_rounded),
                    onPressed: () => _showPatternMenu(p),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
