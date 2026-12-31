import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../../core/ble/ble_advertiser.dart';
import '../../core/ble/channel_mixer.dart';
import '../../core/ble/logging_gateway.dart';
import '../../core/ble/tx_log.dart';
import '../../core/ble/tx_scheduler.dart';
import '../../core/data/known_devices.dart';
import '../../core/engine/pattern_engine.dart';
import '../../core/models/device_profile.dart';
import '../../core/storage/local_store.dart';
import '../../core/system/lifecycle_watcher.dart';
import '../../core/system/system_controls.dart';
import '../../core/theme/noctwave_sheet.dart';
import '../../core/theme/noctwave_theme.dart';
import '../devices/device_menu.dart';
import 'autopilot_mode.dart';
import 'control_modes.dart';
import 'ai_mode.dart';
import 'gesture_mode.dart';
import 'kegel_mode.dart';
import 'media_mode.dart';
import 'mic_mode.dart';
import 'oled_lock_overlay.dart';
import 'pulsing_active.dart';
import 'rhythms_mode.dart';
import 'sensors_bridge.dart';
import 'sensors_mode.dart';

/// Экран управления устройством (ТЗ 3.2.3): переключатель режимов,
/// рабочая область (MVP — «Пульт»), OLED-замок и нижний док.
class ControlPage extends StatefulWidget {
  const ControlPage({
    super.key,
    required this.device,
    this.store,
    this.initialMode,
    this.accelerometerEvents,
    BleAdvertiserGateway? gateway,
    TxLog? txLog,
  }) : _injectedGateway = gateway,
       _injectedTxLog = txLog;

  final DeviceProfile device;
  final LocalStore? store;
  final String? initialMode;
  final Stream<(double, double, double)>? accelerometerEvents;
  final BleAdvertiserGateway? _injectedGateway;
  final TxLog? _injectedTxLog;

  @override
  State<ControlPage> createState() => _ControlPageState();
}

class _ControlPageState extends State<ControlPage> {
  late final BleAdvertiserGateway _rawGateway =
      widget._injectedGateway ?? MethodChannelBleAdvertiser();

  late final TxLog _txLog = widget._injectedTxLog ?? TxLog();

  late final BleAdvertiserGateway _gateway = LoggingBleGateway(
    _rawGateway,
    _txLog,
  );

  late final AppSettings _settings =
      widget.store?.loadSettings() ?? const AppSettings();

  /// Непрерывная поканальная ротация: моторы не сбрасывают друг друга.
  late final ChannelMixer _mixer = ChannelMixer(
    gateway: _gateway,
    prefixHex: widget.device.broadcastPrefixHex,
    manufacturerId: widget.device.manufacturerId,
    onStopError: () {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Ошибка отправки STOP. Проверь устройство вручную.'),
        ),
      );
    },
  );

  /// Текущая команда каждого канала (для подсветки плиток и записи).
  final Map<String, String> _channelCommands = <String, String>{};

  final SystemControls _systemControls = SystemControls();

  int _modeIndex = 0;
  int _channelIndex = 0;
  bool _txActive = false;
  bool _oledLock = false;
  DateTime? _sessionStart;
  Timer? _sessionTicker;

  final PatternRecorder _recorder = PatternRecorder();
  bool _recording = false;

  late DeviceProfile _profile = widget.device;
  late List<String> _order = orderedModes(_profile, _settings.kegelModule);
  late Set<String> _hidden = _profile.hiddenModes.toSet();
  List<String> get _modes => visibleModes(_order, _hidden);

  int _generation = 0;
  bool _leaving = false;

  /// Поток акселерометра для режима «Сенсоры» (sensors_plus).
  Stream<(double, double, double)>? _accelerometerEvents;
  bool _sensorsProbed = false;

  late final LifecycleWatcher _lifecycle = LifecycleWatcher(
    onBackground: _onAppBackground,
    onForeground: _onAppForeground,
  );

  /// Шла ли передача в момент сворачивания.
  bool _background = false;

  /// Тихий индикатор в шапке: передача прервана сворачиванием.
  bool _showBackgroundHint = false;

  @override
  void initState() {
    super.initState();
    // «Громкость вниз» = экстренный СТОП (ТЗ 3.2.5), если включено.
    _systemControls.onVolumeDown = () {
      if (_settings.volumeDownStop) {
        unawaited(_emergencyStop());
      }
    };
    _lifecycle.start();
    final initial = _modes.indexOf(widget.initialMode ?? '');
    if (initial > 0) {
      _modeIndex = initial;
      _revealMode();
    }
    if (_modes[_modeIndex] == 'Сенсоры') unawaited(_ensureSensors());
    for (final ch in widget.device.channels) {
      _mixer.registerStop(ch.id, ch.stopCmdHex);
    }
  }

  /// iOS: сворачивание или блокировка экрана переносит ServiceUUIDs в
  /// overflow area — пакет становится нечитаемым (ТЗ 5.3). Немедленно
  /// останавливаем устройство, если передача шла. Вместо назойливого
  /// snackbar — тихий индикатор в шапке, который гаснет тапом.
  void _onAppBackground() {
    if (_background || _leaving) return;
    _background = true;
    final wasTransmitting = _mixer.isRunning;
    // Permission and file pickers also make the app inactive. Keep idle
    // panels mounted so their pending selection can complete.
    final mode = _modes[_modeIndex];
    if (wasTransmitting ||
        !const {'Пульт', 'Микрофон', 'Медиа'}.contains(mode)) {
      unawaited(_emergencyStop());
    }
    if (wasTransmitting && !_oledLock && mounted) {
      setState(() => _showBackgroundHint = true);
    }
  }

  void _onAppForeground() {
    _background = false;
  }

  /// Ленивая инициализация акселерометра: сенсор открывается только при
  /// первом входе в режим «Сенсоры» (не держим сенсор зря).
  Future<void> _ensureSensors() async {
    if (_sensorsProbed) return;
    _sensorsProbed = true;
    if (widget.accelerometerEvents != null) {
      setState(() => _accelerometerEvents = widget.accelerometerEvents);
      return;
    }
    try {
      await initSensors();
      _accelerometerEvents = sensorBridge?.accelerometerEvents;
    } catch (_) {
      // sensors_plus недоступен (desktop/тесты) — режим покажет заглушку.
      _accelerometerEvents = null;
    }
    if (mounted) setState(() {});
  }

  DeviceChannel? get _channel {
    final channels = _profile.activeChannels;
    if (channels.isEmpty) return null;
    return channels[_channelIndex.clamp(0, channels.length - 1)];
  }

  @override
  void dispose() {
    _sessionTicker?.cancel();
    _lifecycle.dispose();
    _systemControls.dispose();
    unawaited(_systemControls.setKeepScreenOn(false));
    unawaited(_mixer.dispose());
    super.dispose();
  }

  void _haptic(HapticFeedbackType type) {
    if (!_settings.hapticsEnabled) return;
    switch (type) {
      case HapticFeedbackType.light:
        unawaited(HapticFeedback.lightImpact());
      case HapticFeedbackType.medium:
        unawaited(HapticFeedback.mediumImpact());
      case HapticFeedbackType.heavy:
        unawaited(HapticFeedback.heavyImpact());
    }
  }

  void _startSession() {
    _sessionStart ??= DateTime.now();
    _sessionTicker ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  String _sessionTime() {
    final start = _sessionStart;
    if (start == null) return '00:00';
    final elapsed = DateTime.now().difference(start);
    final mm = elapsed.inMinutes.toString().padLeft(2, '0');
    final ss = (elapsed.inSeconds % 60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  /// Пульт: команда только выбранного канала. Остальные каналы продолжают
  /// вещать свою прежнюю команду (микшер не сбрасывает их).
  Future<void> _sendCommand(String commandHex) async {
    if (_leaving || !mounted) return;
    final channel = _channel;
    if (channel == null) return;
    _startSession();
    _recorder.record(channel.id, commandHex);
    _channelCommands[channel.id] = commandHex;
    _mixer.setCommand(channel.id, commandHex);
    if (!mounted) return;
    setState(() {
      _txActive = true;
    });
  }

  /// Не-пульт режимы (Жест/Автопилот/Сенсоры/Микрофон/Медиа/Кегель):
  /// один уровень u применяется СРАЗУ ко всем моторам.
  void _sendToAll(double u) {
    if (_leaving || !mounted) return;
    if (u <= 0) {
      if (_mixer.isRunning) _stopOutput();
      return;
    }
    _startSession();
    for (final ch in _profile.activeChannels) {
      final cmd = TxScheduler.quantize(
        u: u,
        intensityStepsHex: ch.intensityStepsHex,
        stopCmdHex: ch.stopCmdHex,
      );
      _recorder.record(ch.id, cmd);
      _channelCommands[ch.id] = cmd;
      _mixer.setCommand(ch.id, cmd);
    }
    if (!mounted) return;
    setState(() => _txActive = true);
  }

  /// Команда конкретного канала из жеста (2D) или плеера ритмов.
  void _sendChannel(String channelId, String cmdHex) {
    if (_leaving || !mounted) return;
    if (!_profile.activeChannels.any((c) => c.id == channelId)) return;
    _startSession();
    _recorder.record(channelId, cmdHex);
    _channelCommands[channelId] = cmdHex;
    _mixer.setCommand(
      channelId,
      cmdHex,
      intervalMs: _modes[_modeIndex] == 'Жест' || _modes[_modeIndex] == 'Ритмы'
          ? 100
          : null,
    );
    if (!mounted) return;
    setState(() {
      _txActive = true;
    });
  }

  // The broadcast branch of DeviceDelimitFragment uses 11..19, then 20.
  late final bool _standard =
      widget.device.broadcastPrefixHex ==
          KnownDevices.airPrefix(KnownDevices.rawWbMse) &&
      _profile.activeChannels.length == 1 &&
      listEquals(
        _profile.activeChannels.first.intensityStepsHex,
        KnownDevices.allSteps,
      );

  String _gestureCommand(GestureSample sample, int i) {
    final channel = _profile.activeChannels[i];
    if (_standard && !sample.xy) {
      if (sample.gear < 10) return channel.intensityStepsHex[sample.gear];
      return KnownDevices.airCommand(KnownDevices.rawWbMse, CommandBytes.other);
    }
    return TxScheduler.quantize(
      u: sample.level(i),
      intensityStepsHex: channel.intensityStepsHex,
      stopCmdHex: channel.stopCmdHex,
    );
  }

  void _gestureSample(GestureSample sample) {
    for (final (i, ch) in _profile.activeChannels.indexed) {
      final cmd = _gestureCommand(sample, i);
      if (_channelCommands[ch.id] != cmd) _sendChannel(ch.id, cmd);
    }
  }

  void _stopOutput() {
    for (final ch in _profile.activeChannels) {
      _recorder.record(ch.id, ch.stopCmdHex);
    }
    _channelCommands.clear();
    unawaited(_mixer.stopAll());
    setState(() {
      _txActive = false;
      _sessionTicker?.cancel();
      _sessionTicker = null;
      _sessionStart = null;
    });
  }

  /// Команда из плеера ритмов: готовый HEX для канала.
  void _sendPatternCommand(String channelId, String cmdHex) {
    _sendChannel(channelId, cmdHex);
  }

  /// REC в доке (ТЗ 4.3): запись/остановка записи сессии.
  void _toggleRecording() {
    if (_recording) {
      _finishRecording();
      return;
    }
    _haptic(HapticFeedbackType.medium);
    _recorder.start();
    setState(() => _recording = true);
  }

  Future<void> _finishRecording() async {
    final pattern = _recorder.finish(
      id: 'rec-${DateTime.now().millisecondsSinceEpoch}',
      name:
          'Сессия ${DateTime.now().hour.toString().padLeft(2, '0')}:'
          '${DateTime.now().minute.toString().padLeft(2, '0')}',
      deviceId: widget.device.id,
    );
    setState(() => _recording = false);
    if (pattern.events.isEmpty) return;
    final store = widget.store;
    if (store == null) return;
    // Имя можно уточнить сразу после записи (ТЗ 4.3).
    final name = await showNameSheet(
      context,
      title: 'Сохранить ритм',
      initialValue: pattern.name,
      cancelLabel: 'Отбросить',
    );
    if (name == null || name.isEmpty) return;
    final json = pattern.toJson()..['name'] = name;
    final all = store.loadPatterns()..add(RecordedPattern.fromJson(json));
    await store.savePatterns(all);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Ритм «$name» сохранён (${pattern.events.length} событий)',
        ),
      ),
    );
  }

  /// Сохранить зацикленный жест в «Ритмы» (ТЗ 4.2).
  Future<void> _saveGestureToRhythms(List<GestureSample> samples) async {
    final store = widget.store;
    if (store == null || samples.isEmpty) return;
    final events = <PatternEvent>[];
    final last = <String, String>{};
    for (final sample in samples) {
      for (final (i, ch) in _profile.activeChannels.indexed) {
        final cmd = _gestureCommand(sample, i);
        if (last[ch.id] == cmd) continue;
        last[ch.id] = cmd;
        events.add(
          PatternEvent(atMs: sample.tMs, channelId: ch.id, cmdHex: cmd),
        );
      }
    }
    final pattern = RecordedPattern(
      id: 'gesture-${DateTime.now().millisecondsSinceEpoch}',
      name:
          'Жест ${DateTime.now().hour.toString().padLeft(2, '0')}:'
          '${DateTime.now().minute.toString().padLeft(2, '0')}',
      deviceId: widget.device.id,
      durationMs: samples.last.tMs,
      events: events,
    );
    final all = store.loadPatterns()..add(pattern);
    await store.savePatterns(all);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Жест сохранён в «Ритмы» (${events.length} событий)'),
      ),
    );
  }

  Future<void> _emergencyStop() async {
    // Один тактильный импульс на СТОП (без двойной вибрации).
    _haptic(HapticFeedbackType.heavy);
    for (final ch in _profile.activeChannels) {
      _recorder.record(ch.id, ch.stopCmdHex);
    }
    // Invalidate callbacks synchronously, before awaiting any BLE operation.
    setState(() {
      _generation++;
      _channelCommands.clear();
      _txActive = false;
      _sessionStart = null;
      _sessionTicker?.cancel();
      _sessionTicker = null;
    });
    await _mixer.stopAll();
  }

  void _exitControl() => Navigator.of(context).maybePop();

  void _toggleOledLock() {
    setState(() => _oledLock = !_oledLock);
    // Wakelock: экран не гаснет, пока активен OLED-замок (ТЗ 3.2.4).
    unawaited(_systemControls.setKeepScreenOn(_oledLock));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_oledLock,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) return;
        _leaving = true;
        if (_mixer.isRunning) unawaited(_mixer.stopAll());
      },
      child: Stack(
        children: <Widget>[
          ExcludeSemantics(
            excluding: _oledLock,
            child: IgnorePointer(
              ignoring: _oledLock,
              child: Scaffold(
                appBar: AppBar(
                  leading: IconButton(
                    tooltip: 'Назад',
                    icon: const BackButtonIcon(),
                    onPressed: _exitControl,
                  ),
                  titleSpacing: 4,
                  title: Text(
                    _profile.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  actions: <Widget>[
                    IconButton(
                      tooltip: 'Блокировка касаний',
                      icon: const Icon(Icons.lock_outline_rounded),
                      onPressed: _toggleOledLock,
                    ),
                    IconButton(
                      tooltip: 'Устройство',
                      icon: const Icon(Icons.settings_outlined),
                      onPressed: _showDeviceMenu,
                    ),
                  ],
                ),
                body: Column(
                  children: <Widget>[
                    if (_showBackgroundHint) _backgroundHintBar(),
                    _modeChips(),
                    if (_profile.activeChannels.length > 1 &&
                        _modes[_modeIndex] == 'Пульт')
                      _channelTabs(),
                    Expanded(
                      child: KeyedSubtree(
                        key: ValueKey(_generation),
                        child: _buildModeBody(),
                      ),
                    ),
                    _dock(),
                  ],
                ),
              ),
            ),
          ),
          if (_oledLock)
            Positioned.fill(
              child: OledLockOverlay(
                modeLabel: _modes[_modeIndex],
                txActive: _txActive,
                onUnlock: _toggleOledLock,
                elapsed: _sessionTime(),
                onStop: _emergencyStop,
              ),
            ),
        ],
      ),
    );
  }

  /// Тихий индикатор в шапке вместо snackbar: гаснет тапом по крестику.
  Widget _backgroundHintBar() {
    final colors = NoctwaveColors.of(context);
    return Container(
      width: double.infinity,
      color: colors.surface,
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        children: <Widget>[
          Icon(Icons.info_outline, size: 16, color: colors.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Приложение свернулось. Проверь устройство. '
              'Чтобы экран не гас, включи блокировку касаний.',
              style: TextStyle(fontSize: 12, color: colors.textSecondary),
            ),
          ),
          IconButton(
            icon: Icon(Icons.close, size: 16, color: colors.textSecondary),
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => _showBackgroundHint = false),
          ),
        ],
      ),
    );
  }

  Future<void> _showDeviceMenu() => showDeviceMenu(
    context,
    name: _profile.name,
    editModes: _editModes,
    copyChannels:
        widget.store != null &&
            _profile.broadcastPrefixHex ==
                KnownDevices.airPrefix(KnownDevices.rawWbMse)
        ? _copyChannels
        : null,
    rename: _renameDevice,
    duplicate: _duplicateDevice,
    delete: _deleteDevice,
  );

  Future<void> _copyChannels() async {
    final raw = KnownDevices.rawWbMse;
    final dual = [
      KnownDevices.remoteChannel(raw, bank: 0x30),
      KnownDevices.remoteChannel(raw, bank: 0x40),
    ];
    final options = {
      'Пульт · 01–09': (
        Icons.grid_view_rounded,
        [KnownDevices.remoteChannel(raw)],
      ),
      'Мощность · 11–19': (
        Icons.bolt_rounded,
        KnownDevices.singleMotor().channels,
      ),
      'Канал 1 · 31–39': (Icons.looks_one_rounded, [dual.first]),
      'Канал 2 · 41–49': (Icons.looks_two_rounded, [dual.last]),
      'Оба канала': (Icons.graphic_eq_rounded, dual),
    };
    final name = await showNoctwaveSheet<String>(
      context,
      title: 'Создать копию устройства',
      subtitle:
          'Выбери набор команд. Число каналов не определяет число моторов.',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final label in options.keys)
            WaveAction(
              icon: options[label]!.$1,
              title: label,
              onTap: () => Navigator.pop(ctx, label),
            ),
        ],
      ),
    );
    if (name == null || !mounted) return;
    final store = widget.store!;
    final copy = DeviceProfile.fromJson(
      _profile.toJson()
        ..['id'] = 'channels-${DateTime.now().microsecondsSinceEpoch}'
        ..['name'] = '${_profile.name} · $name'
        ..['channels'] = options[name]!.$2.map((c) => c.toJson()).toList(),
    );
    await store.saveDevices(store.loadDevices()..add(copy));
    if (mounted) _exitControl();
  }

  Future<void> _editModes() async {
    final order = [..._order];
    final hidden = {..._hidden};
    var hideSecond = _profile.hideSecondChannel;
    if (order.every(hidden.contains)) hidden.remove(order.first);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final apply = await showNoctwaveSheet<bool>(
      context,
      title: 'Режимы устройства',
      scrollable: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => SizedBox(
          height: MediaQuery.sizeOf(ctx).height * .7,
          child: Column(
            children: [
              Expanded(
                child: ReorderableListView.builder(
                  padding: EdgeInsets.zero,
                  buildDefaultDragHandles: false,
                  header: _profile.channels.length == 2
                      ? Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          color: scheme.primaryContainer,
                          clipBehavior: Clip.antiAlias,
                          child: SwitchListTile(
                            title: const Text('Показывать второй канал'),
                            subtitle: Text(_profile.channels.last.name),
                            value: !hideSecond,
                            onChanged: (value) =>
                                update(() => hideSecond = !value),
                          ),
                        )
                      : null,
                  itemCount: order.length,
                  onReorderItem: (from, to) =>
                      update(() => order.insert(to, order.removeAt(from))),
                  itemBuilder: (ctx, i) {
                    final mode = order[i];
                    final visible = !hidden.contains(mode);
                    final last =
                        visible &&
                        order.where((m) => !hidden.contains(m)).length == 1;
                    return Container(
                      key: ValueKey(mode),
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: scheme.onSurface.withValues(alpha: .05),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Row(
                        children: [
                          ReorderableDragStartListener(
                            index: i,
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Icon(
                                Icons.drag_handle,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              mode,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: visible
                                    ? scheme.onSurface
                                    : scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          Semantics(
                            label: mode,
                            child: Switch(
                              value: visible,
                              onChanged: last
                                  ? null
                                  : (show) => update(() {
                                      if (show) {
                                        hidden.remove(mode);
                                      } else {
                                        hidden.add(mode);
                                      }
                                    }),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => update(() {
                        order
                          ..clear()
                          ..addAll(availableModes(_settings.kegelModule));
                        hidden.clear();
                        hideSecond = false;
                      }),
                      child: const Text('Сбросить'),
                    ),
                  ),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Готово'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (apply != true || !mounted) return;
    final current = _modes[_modeIndex];
    final changed = hideSecond != _profile.hideSecondChannel;
    if ((changed || hidden.contains(current)) && _mixer.isRunning) {
      _stopOutput();
    }
    setState(() {
      if (changed) {
        _generation++;
        _channelIndex = 0;
      }
      _order = order;
      _hidden = hidden;
      _modeIndex = hidden.contains(current) ? 0 : _modes.indexOf(current);
      _profile = DeviceProfile.fromJson(
        _profile.toJson()
          ..['hideSecondChannel'] = hideSecond
          ..['modeOrder'] = order
          ..['hiddenModes'] = hidden.toList(),
      );
    });
    _revealMode();
    if (_modes[_modeIndex] == 'Сенсоры') unawaited(_ensureSensors());
    final store = widget.store;
    if (store == null) return;
    final devices = store.loadDevices();
    final index = devices.indexWhere((d) => d.id == _profile.id);
    if (index < 0) return;
    devices[index] = _profile;
    await store.saveDevices(devices);
  }

  Future<void> _renameDevice() async {
    final store = widget.store;
    if (store == null) return;
    final name = await showNameSheet(
      context,
      title: 'Переименовать',
      initialValue: _profile.name,
    );
    if (name == null || name.isEmpty || !mounted) return;
    final devices = store.loadDevices();
    final idx = devices.indexWhere((d) => d.id == widget.device.id);
    if (idx < 0) return;
    final json = devices[idx].toJson()..['name'] = name;
    devices[idx] = DeviceProfile.fromJson(json);
    await store.saveDevices(devices);
    if (!mounted) return;
    setState(() => _profile = devices[idx]);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Переименовано в «$name»')));
  }

  Future<void> _duplicateDevice() async {
    final store = widget.store;
    if (store == null) return;
    final json = _profile.toJson()
      ..['id'] =
          'copy-${widget.device.id}-${DateTime.now().millisecondsSinceEpoch}'
      ..['name'] = '${_profile.name} (копия)';
    final devices = store.loadDevices()..add(DeviceProfile.fromJson(json));
    await store.saveDevices(devices);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Копия создана')));
  }

  Future<void> _deleteDevice() async {
    final store = widget.store;
    if (store == null) return;
    final confirmed = await confirmDeviceDeletion(context, _profile.name);
    if (!confirmed || !mounted) return;
    final devices = store
        .loadDevices()
        .where((d) => d.id != widget.device.id)
        .toList();
    await store.saveDevices(devices);
    if (!mounted) return;
    await _emergencyStop();
    if (mounted) Navigator.of(context).pop();
  }

  /// Рабочая область выбранного режима (ТЗ 3.2.3).
  Widget _buildModeBody() {
    final modeName = _modeIndex < _modes.length ? _modes[_modeIndex] : '';
    // Не-пульт режимы управляют всеми моторами сразу.
    final generation = _generation;
    bool active() =>
        mounted &&
        !_leaving &&
        !_background &&
        generation == _generation &&
        modeName == _modes[_modeIndex];
    void sendU(double u) {
      if (active()) _sendToAll(u);
    }

    switch (modeName) {
      case 'Пульт':
        return _remoteMode();
      case 'Жест':
        return GestureMode(
          dual: _profile.activeChannels.length == 2,
          onSample: (sample) {
            if (active()) _gestureSample(sample);
          },
          onStop: _stopOutput,
          onSave: (samples) => unawaited(_saveGestureToRhythms(samples)),
        );
      case 'Ритмы':
        return widget.store == null
            ? _placeholderMode('Ритмы')
            : RhythmsMode(
                device: widget.device,
                store: widget.store!,
                onStop: _stopOutput,
                onCommand: (channelId, cmdHex) {
                  if (active()) _sendPatternCommand(channelId, cmdHex);
                },
              );
      case 'ИИ-пилот':
        return AiMode(
          store: widget.store,
          deviceId: widget.device.id,
          channels: _profile.activeChannels,
          send: (id, cmd) {
            if (active()) _sendChannel(id, cmd);
          },
          stop: () {
            if (active()) _stopOutput();
          },
        );
      case 'Автопилот':
        return AutopilotMode(onSample: sendU);
      case 'Сенсоры':
        return _accelerometerEvents == null
            ? _placeholderMode('Сенсоры (акселерометр недоступен)')
            : SensorsMode(
                onSample: sendU,
                accelerometerEvents: _accelerometerEvents!,
                onLock: _toggleOledLock,
              );
      case 'Микрофон':
        return MicMode(onSample: sendU);
      case 'Медиа':
        return MediaMode(onSample: sendU);
      case 'Кегель':
        return KegelMode(onIntensity: sendU);
      default:
        return _placeholderMode(modeName);
    }
  }

  final _selectedMode = GlobalKey();

  void _revealMode() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final chip = _selectedMode.currentContext;
      if (chip != null) Scrollable.ensureVisible(chip, alignment: .5);
    });
  }

  Widget _modeChips() {
    final scheme = Theme.of(context).colorScheme;
    final modes = _modes;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          for (final (i, mode) in modes.indexed)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                key: i == _modeIndex ? _selectedMode : ValueKey(mode),
                showCheckmark: false,
                shape: const StadiumBorder(),
                selectedColor: scheme.onPrimaryContainer,
                side: BorderSide.none,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                avatar: Icon(
                  modeIcons[mode],
                  size: 19,
                  color: i == _modeIndex
                      ? scheme.surface
                      : scheme.onSurfaceVariant,
                ),
                label: Text(
                  mode,
                  style: TextStyle(
                    color: i == _modeIndex ? scheme.surface : scheme.onSurface,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                selected: _modeIndex == i,
                onSelected: (_) {
                  if (i == _modeIndex) return;
                  _haptic(HapticFeedbackType.light);
                  if (_mixer.isRunning) _stopOutput();
                  setState(() => _modeIndex = i);
                  _revealMode();
                  if (mode == 'Сенсоры') unawaited(_ensureSensors());
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _channelTabs() {
    final scheme = Theme.of(context).colorScheme;
    final channels = _profile.activeChannels;
    final tabs = [
      for (final (i, ch) in channels.indexed)
        Semantics(
          selected: i == _channelIndex,
          button: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() => _channelIndex = i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              constraints: const BoxConstraints(minHeight: 46),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: i == _channelIndex ? scheme.primaryContainer : null,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (_channelCommands.containsKey(ch.id)) ...[
                    Icon(
                      Icons.graphic_eq_rounded,
                      size: 18,
                      color: scheme.tertiary,
                      semanticLabel: 'Выбрана команда',
                    ),
                    const SizedBox(width: 4),
                  ],
                  Flexible(
                    child: Text(
                      ch.name,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      style: TextStyle(
                        color: i == _channelIndex
                            ? scheme.onPrimaryContainer
                            : scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
    ];
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 5, 16, 2),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: channels.length == 2
          ? Row(children: [for (final tab in tabs) Expanded(child: tab)])
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final tab in tabs) SizedBox(width: 130, child: tab),
                ],
              ),
            ),
    );
  }

  Widget _remoteMode() {
    final channel = _channel;
    if (channel == null) {
      return const Center(child: Text('У устройства нет каналов'));
    }
    final remote =
        channel.presets.length == 9 &&
        channel.presets.every((p) => p.id.startsWith('remote_'));
    final steps = remote
        ? channel.presets.map((p) => p.cmdHex).toList()
        : channel.intensityStepsHex.skip(1).toList();
    // Активный режим именно этого канала: переключение канала не меняет
    // подсветку других и не сбрасывает их команды.
    final activeHex = _channelCommands[channel.id];
    final scale = MediaQuery.textScalerOf(context).scale(13);
    final columns = scale > 18 ? 2 : 3;
    return LayoutBuilder(
      builder: (context, box) {
        final width = (box.maxWidth - 32 - (columns - 1) * 10) / columns;
        final height = ((box.maxHeight - 52) / 3).clamp(
          width * .86,
          width * 1.18,
        );
        return GridView.count(
          padding: const EdgeInsets.all(16),
          crossAxisCount: columns,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: width / height,
          children: [
            for (var i = 0; i < steps.length; i++)
              PulsingActive(
                intensity: activeHex != steps[i]
                    ? 0
                    : remote
                    ? (i < 3 ? (i + 1) / 3 : .6)
                    : (i + 1) / steps.length,
                enabled:
                    _settings.pulseAnimation &&
                    !MediaQuery.disableAnimationsOf(context),
                child: _ModeTile(
                  label: remote ? channel.presets[i].label : 'Режим ${i + 1}',
                  index: i,
                  active: activeHex == steps[i],
                  onTap: () {
                    _haptic(HapticFeedbackType.light);
                    unawaited(_sendCommand(steps[i]));
                  },
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _placeholderMode(String mode) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(
            Icons.construction_outlined,
            size: 48,
            color: NoctwaveColors.of(context).textSecondary,
          ),
          const SizedBox(height: 12),
          Text(
            'Режим «$mode» недоступен',
            style: TextStyle(color: NoctwaveColors.of(context).textSecondary),
          ),
        ],
      ),
    );
  }

  /// Закреплённый нижний док (ТЗ 3.2.3): TX · REC · СТОП.
  Widget _dock() {
    final scheme = Theme.of(context).colorScheme;
    final compact =
        MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(14) > 18;
    final status = _txActive ? scheme.tertiary : scheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              flex: 5,
              child: Semantics(
                label: _txActive ? 'Выбрана команда' : 'Нет активных команд',
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.graphic_eq_rounded,
                            color: status,
                            size: 16,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'TX',
                            style: TextStyle(
                              color: status,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        _sessionTime(),
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 19,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              flex: 5,
              child: Tooltip(
                message: _recording
                    ? 'Закончить запись ритма'
                    : 'Записать ритм',
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    foregroundColor: scheme.onSurface,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    backgroundColor: _recording
                        ? scheme.error.withValues(alpha: .13)
                        : scheme.surface,
                    side: BorderSide(
                      color: _recording ? scheme.error : scheme.outlineVariant,
                    ),
                  ),
                  onPressed: _toggleRecording,
                  child: FittedBox(
                    child: Row(
                      children: [
                        Icon(
                          _recording
                              ? Icons.stop_circle
                              : Icons.fiber_manual_record,
                          color: NoctwavePalette.accentHigh,
                          size: 16,
                        ),
                        const SizedBox(width: 4),
                        Text(_recording && !compact ? 'STOP REC' : 'REC'),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 9,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: NoctwavePalette.stop,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(48, 56),
                ),
                onPressed: () => unawaited(_emergencyStop()),
                child: const FittedBox(
                  child: Row(
                    children: [
                      Icon(Icons.stop_rounded, size: 26),
                      SizedBox(width: 6),
                      Text(
                        'СТОП',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeTile extends StatelessWidget {
  const _ModeTile({
    required this.label,
    required this.index,
    required this.active,
    required this.onTap,
  });

  final String label;
  final int index;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = scheme.brightness == Brightness.dark
        ? Color.lerp(scheme.primary, scheme.onPrimaryContainer, .52)!
        : scheme.primary;
    final foreground = selected.computeLuminance() > .179
        ? Colors.black
        : Colors.white;
    final tone = switch (index) {
      3 || 7 => scheme.tertiary,
      4 || 8 => Color.lerp(scheme.onPrimaryContainer, scheme.tertiary, .5)!,
      _ => scheme.onPrimaryContainer,
    };
    final radius = BorderRadius.circular(24);
    return Semantics(
      selected: active,
      button: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: active
                ? [selected, selected]
                : [
                    Color.alphaBlend(
                      tone.withValues(alpha: .075),
                      scheme.surface,
                    ),
                    scheme.surface,
                  ],
          ),
          borderRadius: radius,
          border: Border.all(
            color: active ? scheme.onPrimaryContainer : scheme.outlineVariant,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (active)
                  Positioned(
                    top: 8,
                    right: 9,
                    child: Icon(
                      Icons.check_rounded,
                      size: 17,
                      color: foreground,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 8,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: FittedBox(
                          child: CustomPaint(
                            size: const Size(54, 46),
                            painter: _PatternMark(
                              index,
                              active ? foreground : tone,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          color: active ? foreground : scheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Условные знаки программ. Форма импульсов зависит от прошивки.
class _PatternMark extends CustomPainter {
  const _PatternMark(this.index, this.color);
  final int index;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final brush = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.4;
    canvas.translate(size.width / 2, size.height / 2);
    if (index < 3) {
      for (var i = 0; i <= index; i++) {
        final y = (i - index / 2) * 11;
        canvas.drawPath(
          Path()
            ..moveTo(-20, y + 1)
            ..cubicTo(-6, y - 15, 6, y + 15, 20, y - 1),
          brush,
        );
      }
      return;
    }
    final path = Path();
    for (var k = 0; k <= 120; k++) {
      final a = k * math.pi / 60;
      final r = 15 + 5 * math.cos((index == 3 ? 5 : 8) * a);
      final point = switch (index) {
        4 => Offset(21 * math.cos(a), 12 * math.sin(2 * a)),
        5 => Offset(18 * math.sin(3 * a), 18 * math.sin(2 * a)),
        6 => Offset(
          18 * math.sin(a) + 4 * math.sin(5 * a),
          18 * math.cos(a) + 4 * math.cos(5 * a),
        ),
        7 => Offset(
          20 * math.pow(math.sin(a), 3).toDouble(),
          2 -
              15 * math.cos(a) +
              6 * math.cos(2 * a) +
              2 * math.cos(3 * a) +
              math.cos(4 * a),
        ),
        _ => Offset(r * math.sin(a), -r * math.cos(a)),
      };
      if (k == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    canvas.drawPath(path..close(), brush);
  }

  @override
  bool shouldRepaint(_PatternMark old) =>
      index != old.index || color != old.color;
}

/// Типы тактильного отклика (ТЗ 3.1 Haptics).
enum HapticFeedbackType { light, medium, heavy }
