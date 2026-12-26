import 'dart:async';

import 'ble_advertiser.dart';

/// Непрерывная поканальная передача.
///
/// Тайминги сверены с оригиналом (`BleManager24.h`):
/// - реклама держится 1 с, затем `stopAdvertising`;
/// - между пакетами ≥ 60 мс;
/// - одинаковый payload в пределах 300 мс игнорируется (дедуп).
///
/// Устройство помнит последнюю команду КАЖДОГО канала и работает, пока
/// получает broadcast. iOS может вещать только один пакет за раз, поэтому
/// активные каналы чередуются (round-robin) — каждый канал обновляется
/// чаще watchdog, и включение одного мотора НЕ сбрасывает другой.
class ChannelMixer {
  ChannelMixer({
    required this._gateway,
    required this._prefixHex,
    required this._manufacturerId,
    this.tickMs = 250,
    this.advWindowMs = 1000,
    this.dedupeMs = 300,
    this.onStopError,
  });

  final BleAdvertiserGateway _gateway;
  final String _prefixHex;
  final int _manufacturerId;

  /// Интервал между пакетами ротации (≥60 мс по оригиналу).
  final int tickMs;

  /// Сколько держится реклама одного пакета (1 с в оригинале).
  final int advWindowMs;

  /// Дедуп одинакового payload в пределах этого окна.
  final int dedupeMs;
  final void Function()? onStopError;

  /// channelId → текущая команда (null/стоп = канал не вещаем).
  final Map<String, String> _active = <String, String>{};
  final Map<String, String> _stopCmd = <String, String>{};

  Timer? _timer;
  int _cursor = 0;
  bool _sending = false;
  int _stopEpoch = 0;
  bool _stopping = false;
  String _lastPayloadHex = '';
  int _lastPayloadAt = 0;

  bool get isRunning => _timer?.isActive ?? false;

  /// Регистрирует стоп-команду канала (для корректного СТОП).
  void registerStop(String channelId, String stopHex) {
    _stopCmd[channelId] = stopHex;
  }

  /// Устанавливает команду канала и запускает непрерывное вещание.
  void setCommand(String channelId, String cmdHex, {int? intervalMs}) {
    _active[channelId] = cmdHex;
    _ensureRunning(intervalMs ?? tickMs);
  }

  /// Останавливает канал: шлёт его стоп и убирает из ротации.
  void stopChannel(String channelId) {
    final stop = _stopCmd[channelId];
    _active.remove(channelId);
    if (stop != null) {
      unawaited(
        _gateway.broadcastStop(
          prefixHex: _prefixHex,
          stopHex: stop,
          manufacturerId: _manufacturerId,
          durationMs: 700,
        ).catchError((Object _) => onStopError?.call()),
      );
    }
    if (_active.isEmpty) _stopTimer();
  }

  /// Полный СТОП: все каналы стоп, ротация остановлена.
  Future<void> stopAll() async {
    _stopTimer();
    _lastPayloadHex = '';
    final stops = _stopCmd.values.toSet().toList();
    _active.clear();
    final epoch = ++_stopEpoch;
    _stopping = true;
    try {
      for (final (index, stop) in stops.indexed) {
        // Both native advertisers replace the previous payload. Allow at
        // least one BALANCED advertising interval before the next stop.
        if (index > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        if (epoch != _stopEpoch) return;
        try {
          await _gateway.broadcastStop(
            prefixHex: _prefixHex,
            stopHex: stop,
            manufacturerId: _manufacturerId,
            durationMs: 700,
          );
        } catch (_) {
          onStopError?.call();
        }
      }
    } finally {
      if (epoch == _stopEpoch) _stopping = false;
    }
  }

  void _ensureRunning(int intervalMs) {
    if (_timer != null) return;
    _timer = Timer.periodic(Duration(milliseconds: intervalMs), (_) => _tick());
    _tick();
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
    _cursor = 0;
  }

  Future<void> _tick() async {
    if (_stopping || _sending || _active.isEmpty) return;
    _sending = true;
    try {
      final ids = _active.keys.toList();
      _cursor %= ids.length;
      final id = ids[_cursor];
      _cursor++;
      final cmd = _active[id];
      if (cmd == null) return;

      // Дедуп: одинаковый пакет в пределах dedupeMs не повторяем.
      final now = DateTime.now().millisecondsSinceEpoch;
      final payloadKey = '$_prefixHex:$cmd';
      if (payloadKey == _lastPayloadHex && now - _lastPayloadAt < dedupeMs) {
        return;
      }
      _lastPayloadHex = payloadKey;
      _lastPayloadAt = now;

      // Реклама держится advWindowMs (1 с в оригинале), потом гаснет.
      await _gateway.broadcastCommand(
        prefixHex: _prefixHex,
        commandHex: cmd,
        manufacturerId: _manufacturerId,
        durationMs: advWindowMs,
      );
    } finally {
      _sending = false;
    }
  }

  Future<void> dispose() async {
    _stopTimer();
    _active.clear();
  }
}
