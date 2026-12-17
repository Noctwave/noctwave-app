import 'dart:async';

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
import '../../core/theme/noctwave_theme.dart';
import 'autopilot_mode.dart';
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
    this.accelerometerEvents,
    BleAdvertiserGateway? gateway,
    TxLog? txLog,
  }) : _injectedGateway = gateway,
       _injectedTxLog = txLog;

  final DeviceProfile device;
  final LocalStore? store;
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

  /// Список режимов: базовые + опциональные по настройкам Профиля (ТЗ 2).
  /// Музыка и видео объединены в один режим «Медиа» — суть одна:
  /// локальный файл управляет устройством через анализ звука.
  List<String> get _available => <String>[
    'Пульт',
    'Жест',
    'Ритмы',
    'Автопилот',
    'Сенсоры',
    'Микрофон',
    'Медиа',
    if (_settings.kegelModule) 'Кегель',
  ];

  late DeviceProfile _profile = widget.device;
  late List<String> _order = {
    ..._profile.modeOrder.where(_available.contains),
    ..._available,
  }.toList();
  late Set<String> _hidden = _profile.hiddenModes.toSet();
  List<String> get _modes {
    final visible = _order.where((m) => !_hidden.contains(m)).toList();
    return visible.isEmpty ? _order : visible;
  }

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
    if (_modes.first == 'Сенсоры') unawaited(_ensureSensors());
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
    final channels = widget.device.channels;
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
    for (final ch in widget.device.channels) {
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
      widget.device.channels.length == 1 &&
      listEquals(
        widget.device.channels.first.intensityStepsHex,
        KnownDevices.allSteps,
      );

  String _gestureCommand(GestureSample sample, int i) {
    final channel = widget.device.channels[i];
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
    for (final (i, ch) in widget.device.channels.indexed) {
      final cmd = _gestureCommand(sample, i);
      if (_channelCommands[ch.id] != cmd) _sendChannel(ch.id, cmd);
    }
  }

  void _stopOutput() {
    for (final ch in widget.device.channels) {
      _recorder.record(ch.id, ch.stopCmdHex);
    }
    _boost = null;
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
    final controller = TextEditingController(text: pattern.name);
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Сохранить ритм'),
        content: TextField(controller: controller, autofocus: true),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Отбросить'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Сохранить'),
          ),
        ],
      ),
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
      for (final (i, ch) in widget.device.channels.indexed) {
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
    _boost = null;
    for (final ch in widget.device.channels) {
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

  (DeviceChannel, String?)? _boost;
  Future<void> _holdBoostStart() async {
    final channel = _channel;
    if (channel == null) return;
    _boost = (channel, _channelCommands[channel.id]);
    _haptic(HapticFeedbackType.medium);
    await _sendCommand(channel.intensityStepsHex.last);
  }

  Future<void> _holdBoostRelease() async {
    final previous = _boost;
    _boost = null;
    if (previous == null || _leaving || !mounted) return;
    final (channel, cmd) = previous;
    if (cmd != null) {
      _sendChannel(channel.id, cmd);
    } else if (_channelCommands.length == 1) {
      _stopOutput();
    } else {
      _recorder.record(channel.id, channel.stopCmdHex);
      _mixer.stopChannel(channel.id);
      setState(() => _channelCommands.remove(channel.id));
    }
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
                    icon: const Icon(Icons.arrow_back),
                    onPressed: _exitControl,
                  ),
                  title: Text(_profile.name),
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
                    if (widget.device.channels.length > 1 &&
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
              'Передача прервана: приложение сворачивалось. '
              'OLED-замок (🌙) держит экран активным.',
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

  /// Меню устройства из шапки управления: переименовать, дублировать,
  /// удалить.
  void _showDeviceMenu() {
    showModalBottomSheet<void>(
      isScrollControlled: true,
      context: context,
      backgroundColor: NoctwaveColors.of(context).surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('Настроить режимы'),
              onTap: () {
                Navigator.pop(sheetContext);
                _editModes();
              },
            ),
            if (widget.store != null &&
                _profile.broadcastPrefixHex ==
                    KnownDevices.airPrefix(KnownDevices.rawWbMse))
              ListTile(
                leading: const Icon(Icons.graphic_eq),
                title: const Text('Схема команд'),
                subtitle: const Text('Проверить каналы на отдельной копии'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _copyChannels();
                },
              ),
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline),
              title: const Text('Переименовать'),
              onTap: () {
                Navigator.pop(sheetContext);
                unawaited(_renameDevice());
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy_outlined),
              title: const Text('Дублировать'),
              onTap: () {
                Navigator.pop(sheetContext);
                unawaited(_duplicateDevice());
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.delete_outline,
                color: NoctwavePalette.stop,
              ),
              title: const Text('Удалить устройство'),
              onTap: () {
                Navigator.pop(sheetContext);
                unawaited(_deleteDevice());
              },
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Future<void> _copyChannels() async {
    final dual = KnownDevices.dualMotor().channels;
    final options = {
      'Общий · 11–19': KnownDevices.singleMotor().channels,
      'Толчки · 31–39': [dual.first],
      'Вибрация · 41–49': [dual.last],
      'Оба канала': dual,
    };
    final name = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('Создать копию устройства'),
              subtitle: Text(
                'Выбери набор команд. Число каналов не определяет число моторов.',
              ),
            ),
            for (final label in options.keys)
              ListTile(
                title: Text(label),
                onTap: () => Navigator.pop(ctx, label),
              ),
          ],
        ),
      ),
    );
    if (name == null || !mounted) return;
    final store = widget.store!;
    final copy = DeviceProfile.fromJson(
      _profile.toJson()
        ..['id'] = 'channels-${DateTime.now().microsecondsSinceEpoch}'
        ..['name'] = '${_profile.name} · $name'
        ..['channels'] = options[name]!.map((c) => c.toJson()).toList(),
    );
    await store.saveDevices(store.loadDevices()..add(copy));
    if (mounted) _exitControl();
  }

  Future<void> _editModes() async {
    final order = [..._order];
    final hidden = {..._hidden};
    if (order.every(hidden.contains)) hidden.remove(order.first);
    final apply = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(ctx).height * .73,
            child: Column(
              children: [
                ListTile(
                  title: const Text('Режимы устройства'),
                  trailing: TextButton(
                    onPressed: () => update(() {
                      order
                        ..clear()
                        ..addAll(_available);
                      hidden.clear();
                    }),
                    child: const Text('Сбросить'),
                  ),
                ),
                Expanded(
                  child: ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    itemCount: order.length,
                    onReorderItem: (from, to) =>
                        update(() => order.insert(to, order.removeAt(from))),
                    itemBuilder: (ctx, i) {
                      final mode = order[i];
                      final visible = !hidden.contains(mode);
                      return ListTile(
                        key: ValueKey(mode),
                        title: Text(mode),
                        leading: ReorderableDragStartListener(
                          index: i,
                          child: const Padding(
                            padding: EdgeInsets.all(10),
                            child: Icon(Icons.drag_handle),
                          ),
                        ),
                        trailing: Switch(
                          value: visible,
                          onChanged:
                              visible &&
                                  order
                                          .where((m) => !hidden.contains(m))
                                          .length ==
                                      1
                              ? null
                              : (v) => update(() {
                                  if (v) {
                                    hidden.remove(mode);
                                  } else {
                                    hidden.add(mode);
                                  }
                                }),
                        ),
                      );
                    },
                  ),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Готово'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (apply != true || !mounted) return;
    final current = _modes[_modeIndex];
    if (hidden.contains(current) && _mixer.isRunning) _stopOutput();
    setState(() {
      _order = order;
      _hidden = hidden;
      _modeIndex = hidden.contains(current) ? 0 : _modes.indexOf(current);
      _profile = DeviceProfile.fromJson(
        _profile.toJson()
          ..['modeOrder'] = order
          ..['hiddenModes'] = hidden.toList(),
      );
    });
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
    final controller = TextEditingController(text: _profile.name);
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Переименовать'),
        content: TextField(controller: controller, autofocus: true),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Удалить «${widget.device.name}»?'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: NoctwavePalette.stop,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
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
          dual: widget.device.channels.length == 2,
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

  static const _modeIcons = {
    'Пульт': Icons.grid_view_rounded,
    'Жест': Icons.gesture_rounded,
    'Ритмы': Icons.graphic_eq_rounded,
    'Автопилот': Icons.auto_awesome_rounded,
    'Сенсоры': Icons.vibration_rounded,
    'Микрофон': Icons.mic_none_rounded,
    'Медиа': Icons.play_circle_outline_rounded,
    'Кегель': Icons.timer_outlined,
  };

  Widget _modeChips() {
    final accent = Theme.of(context).colorScheme.primary;
    return SizedBox(
      height: 60,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        itemCount: _modes.length,
        separatorBuilder: (context, index) => const SizedBox(width: 8),
        itemBuilder: (context, i) => ChoiceChip(
          showCheckmark: false,
          shape: const StadiumBorder(),
          selectedColor: accent.withValues(alpha: .18),
          side: BorderSide(
            color: _modeIndex == i
                ? accent.withValues(alpha: .55)
                : NoctwaveColors.of(context).outline,
          ),
          avatar: Icon(
            _modeIcons[_modes[i]],
            size: 17,
            color: _modeIndex == i
                ? accent
                : NoctwaveColors.of(context).textSecondary,
          ),
          label: Text(_modes[i]),
          selected: _modeIndex == i,
          onSelected: (_) {
            _haptic(HapticFeedbackType.light);
            if (i == _modeIndex) return;
            if (_mixer.isRunning) _stopOutput();
            setState(() => _modeIndex = i);
            if (_modes[i] == 'Сенсоры') unawaited(_ensureSensors());
          },
        ),
      ),
    );
  }

  Widget _channelTabs() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        children: <Widget>[
          for (var i = 0; i < widget.device.channels.length; i++) ...<Widget>[
            ChoiceChip(
              label: Text(widget.device.channels[i].name),
              selected: _channelIndex == i,
              onSelected: (_) => setState(() => _channelIndex = i),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  Widget _remoteMode() {
    final channel = _channel;
    if (channel == null) {
      return const Center(child: Text('У устройства нет каналов'));
    }
    final steps = channel.intensityStepsHex
        .skip(1) // индекс 0 — стоп, отдельная кнопка в доке
        .toList();
    final maxHex = channel.intensityStepsHex.last;
    // Активный режим именно этого канала: переключение канала не меняет
    // подсветку других и не сбрасывает их команды.
    final activeHex = _channelCommands[channel.id];
    return GridView.count(
      padding: const EdgeInsets.all(16),
      crossAxisCount: 3,
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      childAspectRatio: 1.0,
      children: <Widget>[
        for (var i = 0; i < steps.length; i++)
          PulsingActive(
            intensity: activeHex == steps[i] ? (i + 1) / steps.length : 0,
            enabled: _settings.pulseAnimation,
            child: _ModeTile(
              label: 'Режим ${i + 1}',
              icon: _modeIcon(i + 1),
              active: activeHex == steps[i],
              intensity: (i + 1) / steps.length,
              onTap: () {
                _haptic(HapticFeedbackType.light);
                unawaited(_sendCommand(steps[i]));
              },
            ),
          ),
        // «Максимум» — последняя плитка сетки (не отдельная кнопка).
        // Тап = максимум; удержание = буст с возвратом при отпускании.
        PulsingActive(
          intensity: activeHex == maxHex ? 1 : 0,
          enabled: _settings.pulseAnimation,
          child: _ModeTile(
            label: 'Максимум',
            icon: Icons.bolt,
            active: activeHex == maxHex,
            intensity: 1,
            onTap: () {
              _haptic(HapticFeedbackType.light);
              unawaited(_sendCommand(maxHex));
            },
            onHoldStart: () => unawaited(_holdBoostStart()),
            onHoldEnd: () => unawaited(_holdBoostRelease()),
          ),
        ),
      ],
    );
  }

  /// Иконка режима по номеру (как в официальном приложении).
  IconData _modeIcon(int n) {
    switch (n) {
      case 1:
        return Icons.air;
      case 2:
        return Icons.filter_vintage;
      case 3:
        return Icons.waves;
      case 4:
        return Icons.swap_calls;
      case 5:
        return Icons.local_fire_department;
      case 6:
        return Icons.cyclone;
      case 7:
        return Icons.water_drop;
      case 8:
        return Icons.blur_circular;
      case 9:
        return Icons.grass;
      default:
        return Icons.toys_outlined;
    }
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
    final colors = NoctwaveColors.of(context);
    final compact =
        MediaQuery.sizeOf(context).width < 390 ||
        MediaQuery.textScalerOf(context).scale(14) > 17;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outline)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: <Widget>[
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _txActive
                            ? NoctwavePalette.accentHigh
                            : colors.textSecondary.withValues(alpha: 0.4),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'TX',
                      style: TextStyle(
                        color: _txActive
                            ? NoctwavePalette.accentHigh
                            : colors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  _sessionTime(),
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.textSecondary,
                    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const Spacer(),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                foregroundColor: colors.textPrimary,
                padding: compact
                    ? const EdgeInsets.symmetric(horizontal: 10)
                    : null,
                backgroundColor: _recording
                    ? NoctwavePalette.stop.withValues(alpha: 0.2)
                    : colors.surface,
                side: BorderSide(
                  color: _recording ? NoctwavePalette.stop : colors.outline,
                ),
              ),
              icon: Icon(
                _recording ? Icons.stop_circle : Icons.fiber_manual_record,
                color: NoctwavePalette.stop,
                size: 16,
              ),
              label: Text(_recording && !compact ? 'STOP REC' : 'REC'),
              onPressed: _toggleRecording,
            ),
            const SizedBox(width: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: NoctwavePalette.stop,
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 10 : 28,
                  vertical: 16,
                ),
              ),
              icon: const Icon(Icons.stop),
              label: const Text(
                'СТОП',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              onPressed: () => unawaited(_emergencyStop()),
            ),
          ],
        ),
      ),
    );
  }
}

/// Плитка режима пульта: иконка + подпись, динамический акцент.
class _ModeTile extends StatelessWidget {
  const _ModeTile({
    required this.label,
    required this.icon,
    required this.active,
    required this.intensity,
    required this.onTap,
    this.onHoldStart,
    this.onHoldEnd,
  });

  final String label;
  final IconData icon;
  final bool active;
  final double intensity;
  final VoidCallback onTap;
  final VoidCallback? onHoldStart;
  final VoidCallback? onHoldEnd;

  @override
  Widget build(BuildContext context) {
    // Акцент из темы (выбранный пользователем) → коралл по интенсивности.
    final base = Theme.of(context).colorScheme.primary;
    final accent = NoctwavePalette.accentForIntensity(intensity, from: base);
    final colors = NoctwaveColors.of(context);
    return GestureDetector(
      onLongPressStart: onHoldStart == null ? null : (_) => onHoldStart!(),
      onLongPressCancel: onHoldEnd,
      onLongPressEnd: onHoldEnd == null ? null : (_) => onHoldEnd!(),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.alphaBlend(
                accent.withValues(alpha: active ? .29 : .09),
                colors.surface,
              ),
              colors.surface,
            ],
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: active ? accent : colors.outline,
            width: active ? 1.5 : 1,
          ),
          boxShadow: active
              ? <BoxShadow>[
                  BoxShadow(
                    color: accent.withValues(alpha: 0.25),
                    blurRadius: 16,
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(22),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Flexible(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 240),
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: active ? accent : accent.withValues(alpha: .13),
                      ),
                      child: Icon(
                        icon,
                        size: 25,
                        color: active
                            ? (accent.computeLuminance() > .4
                                  ? Colors.black
                                  : Colors.white)
                            : Color.lerp(accent, colors.textPrimary, .24),
                      ),
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: active ? accent : colors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Типы тактильного отклика (ТЗ 3.1 Haptics).
enum HapticFeedbackType { light, medium, heavy }
