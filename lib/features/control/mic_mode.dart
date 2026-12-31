import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';

import '../../core/engine/mic_analyser.dart';
import 'waveform.dart';

/// Режим «Микрофон» (ТЗ 4.4): захват PCM локально (без записи на диск
/// и без сети), скользящий RMS в дБ, Noise Gate и AGC.
/// Разрешение RECORD_AUDIO запрашивается строго при первом входе.
class MicMode extends StatefulWidget {
  const MicMode({super.key, required this.onSample});

  final void Function(double u) onSample;

  @override
  State<MicMode> createState() => _MicModeState();
}

class _MicModeState extends State<MicMode> {
  final AudioRecorder _recorder = AudioRecorder();
  final MicAnalyser _analyser = MicAnalyser(gateThresholdDb: -45);
  StreamSubscription<Uint8List>? _sub;

  bool _active = false;
  bool _permissionDenied = false;
  double _level = 0;

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    unawaited(_recorder.dispose());
    super.dispose();
  }

  Future<void> _start() async {
    // Разрешение — строго по факту входа в режим (ТЗ 7.3).
    final granted = await _recorder.hasPermission();
    if (!mounted) return;
    if (!granted) {
      if (mounted) setState(() => _permissionDenied = true);
      return;
    }
    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 44100,
        numChannels: 1,
      ),
    );
    if (!mounted) return;
    _sub = stream.listen((bytes) {
      if (!mounted) return;
      // PCM16 little-endian → нормализованные float -1..1.
      final samples = <double>[];
      final data = ByteData.sublistView(bytes);
      for (var i = 0; i + 1 < bytes.length; i += 2) {
        samples.add(data.getInt16(i, Endian.little) / 32768.0);
      }
      final u = _analyser.push(samples);
      _level = u;
      widget.onSample(u);
      if (mounted) setState(() {});
    });
    if (mounted) {
      setState(() {
        _active = true;
        _permissionDenied = false;
      });
    }
  }

  Future<void> _stop() async {
    await _sub?.cancel();
    _sub = null;
    try {
      await _recorder.stop();
    } catch (_) {
      // Уже остановлен.
    }
    _analyser.reset();
    if (!mounted) return;
    widget.onSample(0);
    if (mounted) setState(() => _active = false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        SignalPanel(
          title: 'Микрофон',
          icon: _active ? Icons.mic_rounded : Icons.mic_none_rounded,
          level: _active ? _level : 0,
          trailing: Semantics(
            label: 'Управление звуком',
            child: Switch(
              value: _active,
              onChanged: (v) => unawaited(v ? _start() : _stop()),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          _permissionDenied
              ? 'Разреши доступ к микрофону в настройках телефона.'
              : 'Звук обрабатывается на телефоне без записи и отправки в сеть.',
          style: TextStyle(
            color: _permissionDenied ? scheme.error : scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 24),
        Text('Порог шума · ${_analyser.gateThresholdDb.round()} дБ'),
        Slider(
          value: _analyser.gateThresholdDb,
          min: -80,
          max: -20,
          semanticFormatterCallback: (v) => '${v.round()} дБ',
          onChanged: (v) => setState(() => _analyser.gateThresholdDb = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Автоподстройка'),
          subtitle: const Text('Учитывать громкость вокруг'),
          value: _analyser.agcEnabled,
          onChanged: (v) => setState(() => _analyser.agcEnabled = v),
        ),
      ],
    );
  }
}
